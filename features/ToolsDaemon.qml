import QtQuick
import Quickshell
import Quickshell.Io
import qs.Common
import qs.Services
import qs.Modals.FileBrowser

// Tools daemon (screen capture, media tools, app management). IPC target "vors-tools".
// State for the tab is published as global var "tools" (object); recording flag as global var "recording".
// Every destructive action is two-step: the action stages a preview (st.confirm), IPC `confirm` / `cancel` resolves it.
Scope {
    id: root
    property var pluginService: null
    property string pluginId: "vorsShell"
    property var popoutService: null

    readonly property string home: Quickshell.env("HOME")
    readonly property string rev: "?r=" + (PluginService._componentRevisions["vorsShell"] || 0)
    readonly property string dms: Proc.dmsBin
    property var st: ({
            paths: {},
            busy: "",
            status: "",
            recording: false,
            recSecs: 0,
            lastText: "",
            lastColor: null,
            confirm: null
        })
    property var pending: null
    property var jobs: []
    property var jobFails: []
    property int jobTotal: 0
    property int jobSeq: 0
    property var cameraWin: null

    function set(p) {
        st = Object.assign({}, st, p);
        PluginService.setGlobalVar("vorsShell", "tools", st);
    }
    function cfg(k, d) {
        const v = pluginService ? pluginService.loadPluginData(pluginId, "tools." + k, d) : d;
        return v === undefined || v === null ? d : v;
    }
    // Features the user explicitly switched off in the hub.
    function off(id) {
        return pluginService && pluginService.loadPluginData(pluginId, "feature." + id, undefined) === false;
    }
    function have(b) {
        return !!st.paths[b];
    }
    function exe(b) {
        return st.paths[b] || b;
    }
    function script(n) {
        return Qt.resolvedUrl("../scripts/" + n).toString().replace("file://", "");
    }
    function sys(args, cb, timeout) {
        Proc.runCommand("vt.sys." + (jobSeq++), ["python3", "-I", script("tool-sys")].concat(args), (out, code) => {
            let j = null;
            try {
                j = JSON.parse(out);
            } catch (e) {}
            cb(j, code);
        }, 0, timeout || 120000);
    }
    function notify(msg, file) {
        set({
            status: msg
        });
        Quickshell.execDetached([dms, "notify", "-a", "VorsShell", "VorsShell", msg].concat(file ? ["--file", file] : []));
    }
    function copy(text) {
        Quickshell.execDetached([dms, "cl", "copy", "--", text]);
    }
    function lines(s) {
        return (s || "").split("\n").filter(x => x);
    }
    function abs(p) {
        return typeof p === "string" && p.startsWith("/");
    }
    function fmtBytes(b) {
        const u = ["B", "KB", "MB", "GB", "TB"];
        let i = 0;
        while (b >= 1024 && i < 4) {
            b /= 1024;
            i++;
        }
        return b.toFixed(i ? 1 : 0) + " " + u[i];
    }
    function stamp() {
        const d = new Date(), z = n => ("0" + n).slice(-2);
        return d.getFullYear() + z(d.getMonth() + 1) + z(d.getDate()) + "-" + z(d.getHours()) + z(d.getMinutes()) + z(d.getSeconds());
    }
    function derive(p, tag, ext) {
        const i = p.lastIndexOf("."), s = i > p.lastIndexOf("/") ? i : p.length;
        return p.slice(0, s) + "-" + tag + "." + (ext || p.slice(s + 1));
    }
    function need(bin) {
        if (have(bin))
            return "";
        const m = "needs " + bin;
        set({
            status: m
        });
        return m;
    }

    // ---- confirmation ----
    function ask(title, ls, fn) {
        pending = fn;
        set({
            confirm: {
                title: title,
                lines: ls
            }
        });
        return "confirm pending: " + title;
    }
    function confirm() {
        const f = pending;
        pending = null;
        set({
            confirm: null
        });
        if (!f)
            return "nothing pending";
        f();
        return "ok";
    }
    function cancel() {
        pending = null;
        set({
            confirm: null,
            status: "cancelled"
        });
        return "cancelled";
    }

    // ---- job queue (ffmpeg / magick), sequential ----
    function startJobs(label, list) {
        if (st.busy)
            return "busy: " + st.busy;
        if (!list.length)
            return "nothing to do";
        jobs = list;
        jobTotal = list.length;
        jobFails = [];
        set({
            busy: label,
            status: label + " 0/" + jobTotal
        });
        nextJob();
        return "started " + jobTotal;
    }
    function nextJob() {
        if (!jobs.length) {
            const ok = jobTotal - jobFails.length;
            notify(st.busy + ": " + ok + "/" + jobTotal + " done" + (jobFails.length ? " (" + jobFails[0] + ")" : ""), lastOut);
            set({
                busy: ""
            });
            return;
        }
        const j = jobs.shift();
        Proc.runCommand("vt.job." + (jobSeq++), ["sh", "-c", 'exec "$@" 2>&1', "sh"].concat(j.argv), (out, code) => {
            if (code !== 0)
                jobFails.push(out.trim().split("\n").pop());
            else
                lastOut = j.out;
            set({
                status: st.busy + " " + (jobTotal - jobs.length) + "/" + jobTotal
            });
            nextJob();
        }, 0, Proc.noTimeout);
    }
    property string lastOut: ""

    // ---- capture ----
    function screenshot(mode) {
        if (!["region", "window", "full", "all", "scroll", "last"].includes(mode))
            return "mode: region|window|full|all|scroll|last";
        const shelf = PluginService.globalVars["vorsShell"]?.shelf;
        if (!shelf || pluginService?.loadPluginData(pluginId, "shelf.addCaptures", false) !== true) {
            Quickshell.execDetached([dms, "screenshot", mode]);
            return "ok";
        }
        // Screenshots to the shelf: same capture, plus its saved file goes on the shelf.
        Proc.runCommand("vt.shot", [dms, "screenshot", mode, "--json"], (out, code) => {
            try {
                PluginService.globalVars["vorsShell"]?.shelf?.addCapture(JSON.parse(out).path || "");
            } catch (e) {}
        }, 0, Proc.noTimeout);
        return "ok (to shelf)";
    }
    function annotate() {
        const a = cfg("annotator", "") || (have("satty") ? "satty" : have("swappy") ? "swappy" : "");
        if (!a || !have(a))
            return need("satty");
        Quickshell.execDetached(["sh", script("tool-capture"), dms, "annotate", a]);
        return "ok";
    }
    function pin() {
        const dir = (Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/vors-pins";
        Proc.runCommand("vt.pin", [dms, "screenshot", "region", "-d", dir, "--filename", "pin-" + stamp() + ".png", "--no-clipboard", "--no-notify", "--json"], (out, code) => {
            try {
                const p = JSON.parse(out).path;
                PluginService.globalVars["vorsShell"]?.shelf?.addCapture(p);
                const c = Qt.createComponent(Qt.resolvedUrl("../tools/PinWindow.qml") + rev);
                if (c.status === Component.Ready)
                    c.createObject(root, {
                        source: p
                    });
                else
                    console.warn("VorsShell tools: pin window:", c.errorString());
            } catch (e) {
                set({
                    status: "pin cancelled"
                });
            }
        }, 0, Proc.noTimeout);
        return "ok";
    }
    function textFrom(bin, mode, image, label) {
        if (off(mode === "ocr" ? "ocr" : "qr"))
            return "disabled";
        const m = need(bin);
        if (m)
            return m;
        if (image && !abs(image))
            return "absolute path required";
        if (st.busy)
            return "busy: " + st.busy;
        set({
            busy: label
        });
        Proc.runCommand("vt.text", ["sh", script("tool-capture"), dms, mode].concat(image ? [image] : []), (out, code) => {
            const t = out.trim();
            set({
                busy: "",
                lastText: t
            });
            if (code !== 0 || !t) {
                set({
                    status: label + ": nothing found"
                });
                return;
            }
            copy(t);
            notify(label + " copied: " + t.slice(0, 80));
        }, 0, Proc.noTimeout);
        return "ok";
    }
    function ocr() {
        return textFrom("tesseract", "ocr", "", "OCR");
    }
    function qr() {
        return textFrom("zbarimg", "qr", "", "QR");
    }
    function extractText(path) {
        return textFrom("tesseract", "ocr", path, "Extract text");
    }

    function colors(hex) {
        const r = parseInt(hex.slice(1, 3), 16), g = parseInt(hex.slice(3, 5), 16), b = parseInt(hex.slice(5, 7), 16);
        const c = Qt.rgba(r / 255, g / 255, b / 255, 1);
        const h = Math.round(c.hslHue * 360), s = Math.round(c.hslSaturation * 100), l = Math.round(c.hslLightness * 100);
        return {
            hex: hex.toUpperCase(),
            rgb: "rgb(" + r + ", " + g + ", " + b + ")",
            hsl: "hsl(" + (h < 0 ? 0 : h) + ", " + s + "%, " + l + "%)",
            qml: "Qt.rgba(" + (r / 255).toFixed(3) + ", " + (g / 255).toFixed(3) + ", " + (b / 255).toFixed(3) + ", 1)"
        };
    }
    function colorPick() {
        if (off("colorPicker"))
            return "disabled";
        Proc.runCommand("vt.color", [dms, "color", "pick", "--hex"], (out, code) => {
            const m = out.match(/#[0-9a-fA-F]{6}/);
            if (!m)
                return;
            const c = colors(m[0]);
            set({
                lastColor: c
            });
            const f = cfg("colorFormat", "hex");
            copy(c[f] || c.hex);
            notify("Color " + (c[f] || c.hex) + " copied");
        }, 0, Proc.noTimeout);
        return "ok";
    }
    function camera() {
        if (cameraWin) {
            cameraWin.destroy();
            cameraWin = null;
            return "closed";
        }
        const c = Qt.createComponent(Qt.resolvedUrl("../tools/CameraWindow.qml") + rev);
        if (c.status !== Component.Ready) {
            console.info("VorsShell tools: camera unavailable:", c.errorString());
            set({
                status: "camera preview needs QtMultimedia"
            });
            return "unavailable: QtMultimedia not importable";
        }
        cameraWin = c.createObject(root);
        return "opened";
    }

    // ---- recording ----
    Process {
        id: rec
        property string out: ""
        onExited: code => {
            PluginService.setGlobalVar("vorsShell", "recording", false);
            recTimer.stop();
            root.set({
                recording: false,
                recSecs: 0
            });
            root.notify(code === 0 || code === 130 || code === 2 ? "Recording saved" : "Recording failed (" + code + ")", rec.out);
        }
    }
    Timer {
        id: recTimer
        interval: 1000
        repeat: true
        onTriggered: root.set({
            recSecs: root.st.recSecs + 1
        })
    }
    function recordStart(mode) {
        if (off("recording"))
            return "disabled";
        if (rec.running)
            return "already recording";
        if (!["full", "region"].includes(mode))
            return "mode: full|region";
        let be = cfg("recBackend", "auto");
        if (be === "auto")
            be = have("wf-recorder") ? "wf-recorder" : "gpu-screen-recorder";
        if (!have(be))
            return need(be);
        const dir = (cfg("recDir", "") || home + "/Videos/Recordings");
        rec.out = dir + "/rec-" + stamp() + ".mp4";
        rec.command = ["sh", script("tool-record"), dms, be, mode, cfg("recMic", false) ? "1" : "0", cfg("recSys", false) ? "1" : "0", rec.out];
        rec.running = true;
        PluginService.setGlobalVar("vorsShell", "recording", true);
        set({
            recording: true,
            recSecs: 0,
            status: "recording"
        });
        recTimer.start();
        return "recording to " + rec.out;
    }
    function recordStop() {
        if (!rec.running)
            return "not recording";
        rec.signal(2);   // SIGINT: both recorders finalise the file
        return "stopping";
    }
    function recordToggle() {
        return rec.running ? recordStop() : recordStart(cfg("recMode", "full"));
    }

    // ---- media ----
    function files(s) {
        return lines(s).filter(abs);
    }
    function compressVideo(paths, preset) {
        if (off("compressVideo"))
            return "disabled";
        const m = need("ffmpeg");
        if (m)
            return m;
        const pr = {
            high: [23, ""],
            balanced: [28, ""],
            small: [32, "scale=-2:'min(720,ih)'"]
        }[preset || cfg("videoPreset", "balanced")];
        if (!pr)
            return "preset: high|balanced|small";
        return startJobs("Compress", files(paths).map(p => {
            const o = derive(p, "compressed", "mp4");
            return {
                out: o,
                argv: [exe("ffmpeg"), "-nostdin", "-n", "-i", p, "-c:v", "libx264", "-crf", String(pr[0]), "-preset", "medium"].concat(pr[1] ? ["-vf", pr[1]] : [], ["-c:a", "aac", "-b:a", "128k", "-movflags", "+faststart", o])
            };
        }));
    }
    function makeGif(paths) {
        if (off("makeGif"))
            return "disabled";
        const m = need("ffmpeg");
        if (m)
            return m;
        const vf = "fps=" + Math.max(1, parseInt(cfg("gifFps", 12))) + ",scale=" + Math.max(64, parseInt(cfg("gifWidth", 480))) + ":-1:flags=lanczos,split[a][b];[a]palettegen[p];[b][p]paletteuse";
        return startJobs("Make GIF", files(paths).map(p => {
            const o = derive(p, "gif", "gif");
            return {
                out: o,
                argv: [exe("ffmpeg"), "-nostdin", "-n", "-i", p, "-vf", vf, o]
            };
        }));
    }
    function magick(label, id, paths, tag, ext, extra) {
        if (off(id))
            return "disabled";
        const m = need("magick");
        if (m)
            return m;
        return startJobs(label, files(paths).map(p => {
            const o = derive(p, tag, ext);
            return {
                out: o,
                argv: [exe("magick"), p].concat(extra(p), [o])
            };
        }));
    }
    function convertImages(paths, format, maxWidth) {
        const f = format || cfg("imgFormat", "png");
        if (!["png", "jpg", "webp"].includes(f))
            return "format: png|jpg|webp";
        const w = parseInt(maxWidth !== undefined && maxWidth !== "" ? maxWidth : cfg("imgMaxWidth", 0)) || 0;
        return magick("Convert", "imageConvert", paths, "converted", f, () => w > 0 ? ["-resize", w + "x>"] : []);
    }
    // mark starting with "/" = overlay that image file, else text.
    function watermark(paths, mark) {
        const w = mark || cfg("watermark", "");
        if (!w)
            return "no watermark text/image set";
        return magick("Watermark", "watermark", paths, "marked", "", () => w.startsWith("/") ? [w, "-gravity", "southeast", "-geometry", "+24+24", "-composite"] : (have("font") ? ["-font", st.paths.font] : []).concat(["-gravity", "southeast", "-fill", "rgba(255,255,255,0.75)", "-stroke", "rgba(0,0,0,0.6)", "-strokewidth", "1", "-pointsize", "36", "-annotate", "+24+24", w]));
    }

    // ---- file picking (daemon-owned so it survives the popout closing) ----
    readonly property var pickers: ({
            compress: ["Compress video", ["*.mp4", "*.mkv", "*.mov", "*.webm", "*.avi", "*.m4v"], true],
            gif: ["Make GIF from video", ["*.mp4", "*.mkv", "*.mov", "*.webm", "*.avi", "*.m4v"], true],
            convert: ["Convert images", ["*.png", "*.jpg", "*.jpeg", "*.webp", "*.bmp", "*.gif", "*.tiff"], true],
            watermark: ["Watermark images", ["*.png", "*.jpg", "*.jpeg", "*.webp", "*.bmp"], true],
            watermarkImage: ["Pick watermark image", ["*.png", "*.svg", "*.webp"], false],
            extract: ["Extract text from image", ["*.png", "*.jpg", "*.jpeg", "*.webp", "*.bmp", "*.tiff"], false]
        })
    function pick(action) {
        const p = pickers[action];
        if (!p)
            return "action: " + Object.keys(pickers).join("|");
        picker.action = action;
        picker.browserTitle = p[0];
        picker.filters = p[1];
        picker.multiple = p[2];
        picker.open();
        return "ok";
    }
    function picked(action, paths) {
        const j = paths.join("\n");
        if (action === "compress")
            compressVideo(j, "");
        else if (action === "gif")
            makeGif(j);
        else if (action === "convert")
            convertImages(j, "", "");
        else if (action === "watermark")
            watermark(j, "");
        else if (action === "watermarkImage")
            pluginService?.savePluginData(pluginId, "tools.watermark", paths[0]);
        else if (action === "extract")
            extractText(paths[0]);
    }
    FileBrowserModal {
        id: picker
        property string action: ""
        startPath: root.home
        onAccepted: paths => root.picked(action, paths)
    }

    // ---- updates ----
    function updatesOpen() {
        Quickshell.execDetached([dms, "ipc", "call", "systemupdater", "open"]);
        return "ok";
    }
    function updatesCheck() {
        SystemUpdateService.checkForUpdates();
        return "checking";
    }

    // ---- cleaner ----
    function cleanerScan() {
        sys(["cache"], j => set({
                cache: j || []
            }));
        sys(["journal"], j => set({
                journal: j ? j.text : ""
            }));
        return "scanning";
    }
    function trashPaths(paths, done) {
        Proc.runCommand("vt.trash." + (jobSeq++), [dms, "trash", "put"].concat(paths), (out, code) => {
            notify(code === 0 ? "Moved " + paths.length + " item(s) to trash" : "Trash failed: " + out.trim().split("\n").pop());
            if (done)
                done();
        }, 0, 300000);
    }
    function cleanerTrash(names) {
        if (off("cleaner"))
            return "disabled";
        const sel = lines(names).map(n => (st.cache || []).find(c => c.name === n)).filter(c => c);
        if (!sel.length)
            return "no matching cache entries (run cleanerScan)";
        return ask("Move " + sel.length + " cache folder(s) to trash (" + fmtBytes(sel.reduce((a, c) => a + c.bytes, 0)) + ")", sel.map(c => c.path + "  " + fmtBytes(c.bytes)), () => trashPaths(sel.map(c => c.path), cleanerScan));
    }
    function journalVacuum(mb) {
        const n = parseInt(mb) || 200;
        if (n < 10)
            return "min 10 MB";
        const m = need("pkexec") || need("journalctl");
        if (m)
            return m;
        return ask("Vacuum journal to " + n + " MB (needs authentication)", [st.journal || "journalctl --disk-usage"], () => Proc.runCommand("vt.vac", [exe("pkexec"), exe("journalctl"), "--vacuum-size=" + n + "M"], (out, code) => {
                notify(code === 0 ? "Journal vacuumed" : "Journal vacuum failed/cancelled (" + code + ")");
                cleanerScan();
            }, 0, Proc.noTimeout));
    }
    function nixGc() {
        const m = need("pkexec") || need("nix-collect-garbage");
        if (m)
            return m;
        set({
            status: "previewing garbage..."
        });
        sys(["gcpreview"], j => ask("Run nix-collect-garbage -d as root", [(j ? j.dead : "?") + " unreferenced store paths would be deleted", "ALSO deletes all old system/user generations (no rollback)", "Cannot be undone"], () => Proc.runCommand("vt.gc", [exe("pkexec"), exe("nix-collect-garbage"), "-d"], (out, code) => notify(code === 0 ? "Garbage collected" : "nix-collect-garbage failed/cancelled (" + code + ")"), 0, Proc.noTimeout)), 300000);
        return "previewing";
    }

    // ---- messaging downloads ----
    function downloadsScan() {
        sys(["downloads", String(cfg("dlDays", 30)), (cfg("dlDir", "") || home + "/Downloads")], j => set({
                downloads: j || []
            }));
        return "scanning";
    }
    function downloadsClean() {
        if (off("messagingDownloads"))
            return "disabled";
        sys(["downloads", String(cfg("dlDays", 30)), (cfg("dlDir", "") || home + "/Downloads")], j => {
            set({
                downloads: j || []
            });
            if (!j || !j.length) {
                set({
                    status: "no old messaging downloads"
                });
                return;
            }
            ask("Move " + j.length + " old messaging download(s) to trash (" + fmtBytes(j.reduce((a, f) => a + f.bytes, 0)) + ")", j.slice(0, 30).map(f => f.days + "d  " + f.path).concat(j.length > 30 ? ["... and " + (j.length - 30) + " more"] : []), () => trashPaths(j.map(f => f.path), downloadsScan));
        });
        return "scanning";
    }
    // Scheduled routine: unattended by design (opt-in through settings); only trashes, never touches system state.
    function cleanerAuto() {
        const apps = lines(String(cfg("cleanApps", "")).split(",").map(s => s.trim()).join("\n"));
        const dl = cfg("dlAuto", false);
        if (!apps.length && !dl)
            return "nothing configured (tools.cleanApps / tools.dlAuto)";
        sys(["cache"], c => {
            const paths = (c || []).filter(x => apps.includes(x.name)).map(x => x.path);
            const go = extra => {
                const all = paths.concat(extra);
                if (all.length)
                    trashPaths(all);
            };
            if (dl)
                sys(["downloads", String(cfg("dlDays", 30)), (cfg("dlDir", "") || home + "/Downloads")], d => go((d || []).map(f => f.path)));
            else
                go([]);
        });
        pluginService?.savePluginData(pluginId, "tools.cleanLast", Math.floor(Date.now() / 1000));
        return "running";
    }
    Timer {
        interval: 600000
        running: true
        repeat: true
        onTriggered: {
            const s = root.cfg("cleanSchedule", "off");
            if (s === "off")
                return;
            const due = (s === "weekly" ? 7 : 1) * 86400;
            if (Date.now() / 1000 - root.cfg("cleanLast", 0) >= due)
                root.cleanerAuto();
        }
    }

    // ---- uninstaller / package manager ----
    function uninstallList() {
        sys(["installed"], j => set({
                installed: j || []
            }));
        return "listing";
    }
    function okName(kind, name) {
        return ["nix", "flatpak"].includes(kind) && name && !name.startsWith("-") && !name.includes("\n");
    }
    function uninstallScan(kind, name) {
        if (!okName(kind, name))
            return "bad kind/name";
        sys(["leftovers", name], j => set({
                uninst: {
                    kind: kind,
                    name: name,
                    leftovers: j || []
                }
            }));
        return "scanning";
    }
    // leftovers: newline separated paths that must be among the last scan's results.
    function uninstallRun(kind, name, leftovers) {
        if (off("uninstaller"))
            return "disabled";
        if (!okName(kind, name))
            return "bad kind/name";
        const m = need(kind);
        if (m)
            return m;
        const known = ((st.uninst && st.uninst.name === name ? st.uninst.leftovers : []) || []).map(l => l.path);
        const lo = lines(leftovers).filter(p => known.includes(p));
        const argv = kind === "nix" ? [exe("nix"), "profile", "remove", name] : [exe("flatpak"), "uninstall", "-y", name];
        return ask("Remove " + kind + " package " + name, [argv.join(" ")].concat(lo.length ? ["Move to trash:"].concat(lo) : []), () => Proc.runCommand("vt.rm", argv, (out, code) => {
                if (code !== 0) {
                    notify("Remove failed: " + out.trim().split("\n").pop());
                    return;
                }
                notify("Removed " + name);
                if (lo.length)
                    trashPaths(lo);
                uninstallList();
            }, 0, Proc.noTimeout));
    }
    function pkgRemove(kind, name) {
        return uninstallRun(kind, name, "");
    }
    function pkgSearch(q) {
        if (!q || q.startsWith("-"))
            return "empty query";
        set({
            busy: "Searching",
            results: []
        });
        sys(["search", q], j => set({
                busy: "",
                results: j || []
            }), 240000);
        return "searching";
    }
    function pkgInstall(kind, ref) {
        if (!okName(kind, ref) || (kind === "nix" && !ref.startsWith("nixpkgs#")))
            return "ref: nixpkgs#attr (nix) or app id (flatpak)";
        const m = need(kind);
        if (m)
            return m;
        const argv = kind === "nix" ? [exe("nix"), "profile", "install", ref] : [exe("flatpak"), "install", "-y", "flathub", ref];
        return ask("Install " + ref, [argv.join(" ")], () => {
            set({
                busy: "Installing " + ref
            });
            Proc.runCommand("vt.inst", ["sh", "-c", 'exec "$@" 2>&1', "sh"].concat(argv), (out, code) => {
                set({
                    busy: ""
                });
                notify(code === 0 ? "Installed " + ref : "Install failed: " + out.trim().split("\n").pop());
                uninstallList();
            }, 0, Proc.noTimeout);
        });
    }

    // ---- ports ----
    function portsList() {
        sys(["ports"], j => set({
                ports: j || []
            }));
        return "listing";
    }
    function portKill(pid, force) {
        if (off("portManager"))
            return "disabled";
        const e = (st.ports || []).find(p => p.pid === pid);
        if (!e)
            return "pid not in the last ports list (run portsList)";
        return ask((force ? "SIGKILL " : "Terminate ") + e.proc + " (pid " + pid + ") listening on " + e.proto + " :" + e.port, ["kill -" + (force ? "KILL" : "TERM") + " " + pid], () => Proc.runCommand("vt.kill", ["kill", force ? "-KILL" : "-TERM", String(pid)], (out, code) => {
                notify(code === 0 ? "Sent signal to " + e.proc : "kill failed (not your process?)");
                portsTimer.restart();
            }, 0, 10000));
    }
    Timer {
        id: portsTimer
        interval: 800
        onTriggered: root.portsList()
    }

    Component.onCompleted: sys(["which"], j => set({
            paths: j || {}
        }))

    IpcHandler {
        target: "vors-tools"

        function screenshot(mode: string): string {
            return root.screenshot(mode || "region");
        }
        function annotate(): string {
            return root.annotate();
        }
        function pin(): string {
            root.pin();
            return "ok";
        }
        function recordStart(mode: string): string {
            return root.recordStart(mode || root.cfg("recMode", "full"));
        }
        function recordStop(): string {
            return root.recordStop();
        }
        function recordToggle(): string {
            return root.recordToggle();
        }
        function ocr(): string {
            return root.ocr();
        }
        function qr(): string {
            return root.qr();
        }
        function colorPick(): string {
            return root.colorPick();
        }
        function camera(): string {
            return root.camera();
        }
        // paths: newline-separated absolute paths
        function compressVideo(paths: string, preset: string): string {
            return root.compressVideo(paths, preset);
        }
        function convertImages(paths: string, format: string, maxWidth: string): string {
            return root.convertImages(paths, format, maxWidth);
        }
        function watermark(paths: string, mark: string): string {
            return root.watermark(paths, mark);
        }
        function makeGif(paths: string): string {
            return root.makeGif(paths);
        }
        function extractText(path: string): string {
            return root.extractText(path);
        }
        // Opens the file browser for: compress|gif|convert|watermark|watermarkImage|extract, then runs the action on the selection.
        function pick(action: string): string {
            return root.pick(action);
        }
        function updatesOpen(): string {
            return root.updatesOpen();
        }
        function updatesCheck(): string {
            return root.updatesCheck();
        }
        function cleanerScan(): string {
            return root.cleanerScan();
        }
        function cleanerTrash(names: string): string {
            return root.cleanerTrash(names);
        }
        function cleanerAuto(): string {
            return root.cleanerAuto();
        }
        function journalVacuum(mb: string): string {
            return root.journalVacuum(mb);
        }
        function nixGc(): string {
            return root.nixGc();
        }
        function downloadsScan(): string {
            return root.downloadsScan();
        }
        function downloadsClean(): string {
            return root.downloadsClean();
        }
        function uninstallList(): string {
            return root.uninstallList();
        }
        function uninstallScan(kind: string, name: string): string {
            return root.uninstallScan(kind, name);
        }
        function uninstallRun(kind: string, name: string, leftovers: string): string {
            return root.uninstallRun(kind, name, leftovers);
        }
        function pkgSearch(query: string): string {
            return root.pkgSearch(query);
        }
        function pkgInstall(kind: string, ref: string): string {
            return root.pkgInstall(kind, ref);
        }
        function pkgRemove(kind: string, name: string): string {
            return root.pkgRemove(kind, name);
        }
        function portsList(): string {
            return root.portsList();
        }
        function portKill(pid: int, force: bool): string {
            return root.portKill(pid, force);
        }
        function confirm(): string {
            return root.confirm();
        }
        function cancel(): string {
            return root.cancel();
        }
        // Prints the daemon state as JSON (debugging / scripts).
        function state(): string {
            return JSON.stringify(root.st);
        }
    }
}
