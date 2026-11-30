pragma Singleton
import Quickshell

Singleton {
    function searchApplications(q) {
        const s = String(q || "").toLowerCase();
        const apps = DesktopEntries.applications.values.filter(a => !a.noDisplay);
        if (!s) return apps;
        const hit = a => [a.name, a.genericName, a.comment, (a.keywords || []).join(" ")].join(" ").toLowerCase();
        return apps.filter(a => hit(a).includes(s))
            .sort((a, b) => (b.name.toLowerCase().startsWith(s) ? 1 : 0) - (a.name.toLowerCase().startsWith(s) ? 1 : 0));
    }
}
