#!/usr/bin/env python3
"""Unit and end-to-end mTLS pairing/sync security tests for vorsshell/scripts/shelf-sync."""
import asyncio
import base64
import hashlib
import importlib.machinery
import importlib.util
import json
import os
import secrets
import ssl
import subprocess
import tempfile
import unittest
import unittest.mock

SCRIPT = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "vorsshell", "scripts", "shelf-sync")


def load_module():
    loader = importlib.machinery.SourceFileLoader("shelf_sync_mod", SCRIPT)
    spec = importlib.util.spec_from_loader("shelf_sync_mod", loader)
    assert spec is not None
    mod = importlib.util.module_from_spec(spec)
    loader.exec_module(mod)
    return mod


M = load_module()


class ShelfSyncUnitTests(unittest.TestCase):
    def test_sanitize_filename_blocks_traversal(self):
        self.assertEqual(M.sanitize_filename("../../etc/passwd"), "passwd")
        self.assertEqual(M.sanitize_filename("..hidden"), "hidden")
        self.assertEqual(M.sanitize_filename("a/b\\c\x00.txt"), "c_.txt")
        self.assertEqual(M.sanitize_filename("..."), "file")
        self.assertEqual(M.sanitize_filename(""), "file")

    def test_parse_host_port(self):
        self.assertEqual(M.parse_host_port("192.168.1.5", 47850), ("192.168.1.5", 47850))
        self.assertEqual(M.parse_host_port("100.64.0.12:49000", 47850), ("100.64.0.12", 49000))
        self.assertEqual(M.parse_host_port("[fd7a:115c::1]:47850", 47850), ("fd7a:115c::1", 47850))
        with self.assertRaises(ValueError):
            M.parse_host_port("", 47850)

    def test_identity_permissions_and_sas_symmetry(self):
        with tempfile.TemporaryDirectory() as d:
            id_a = M.ensure_identity(os.path.join(d, "a"))
            id_b = M.ensure_identity(os.path.join(d, "b"))
            self.assertEqual(oct(os.stat(id_a["keyPath"]).st_mode & 0o777), "0o600")
            self.assertEqual(len(id_a["fingerprint"]), 64)
            self.assertNotEqual(id_a["deviceId"], id_b["deviceId"])

            na = secrets.token_bytes(32)
            nb = secrets.token_bytes(32)
            sas1 = M.compute_sas_code(id_a["fingerprint"], id_b["fingerprint"], na, nb)
            sas2 = M.compute_sas_code(id_b["fingerprint"], id_a["fingerprint"], na, nb)
            self.assertEqual(sas1, sas2)
            self.assertEqual(len(sas1), 6)

    def test_merge_lww_tombstones_and_remote_path_stripping(self):
        now = M.now_ms()
        local = [
            {"id": "1", "kind": "text", "value": "old", "pinned": False, "addedAt": now - 5000, "updatedAt": now - 5000, "originDevice": "A"},
            {"id": "2", "kind": "link", "value": "https://example.com", "pinned": False, "addedAt": now - 4000, "updatedAt": now - 4000, "originDevice": "A"},
        ]
        remote = [
            {"id": "1", "kind": "text", "value": "updated", "pinned": True, "addedAt": now - 5000, "updatedAt": now - 1000, "originDevice": "B"},
            {"id": "3", "kind": "file", "value": "/etc/shadow", "fileName": "../../secret.txt", "fileSha256": "a" * 64, "fileSize": 10, "addedAt": now, "updatedAt": now, "originDevice": "B"},
        ]
        remote_tombs = {"2": {"updatedAt": now - 100, "originDevice": "B"}}
        merged, tombs, files_needed, changed = M.merge_shelf_states(local, {}, remote, remote_tombs)
        self.assertTrue(changed)
        ids = {it["id"] for it in merged}
        self.assertEqual(ids, {"1"})  # item 2 deleted by tombstone; item 3 deferred to safe download
        self.assertEqual(merged[0]["value"], "updated")
        self.assertTrue(merged[0]["pinned"])
        self.assertIn("2", tombs)
        self.assertEqual(len(files_needed), 1)
        self.assertEqual(files_needed[0]["id"], "3")
        self.assertEqual(files_needed[0]["value"], "")  # remote path stripped!


    def test_identity_needs_no_openssl_binary(self):
        # The live shell has no `openssl` on PATH; the daemon used to die there on first start.
        with tempfile.TemporaryDirectory() as d, unittest.mock.patch.object(
            M.subprocess if hasattr(M, "subprocess") else subprocess, "run", side_effect=FileNotFoundError("openssl")
        ):
            ident = M.ensure_identity(os.path.join(d, "a"))
        self.assertEqual(len(ident["deviceId"]), 16)

    def test_failed_download_keeps_local_item(self):
        now = M.now_ms()
        loc = {"id": "f", "kind": "file", "value": "/home/me/a", "fileSha256": "a" * 64, "addedAt": now, "updatedAt": now}
        rem = {**loc, "value": "", "fileSha256": "b" * 64, "updatedAt": now + 5}
        merged, _, needed, _ = M.merge_shelf_states([loc], {}, [rem], {})
        self.assertEqual([i["id"] for i in needed], ["f"])
        self.assertEqual(merged, [loc])  # not dropped while the new payload is still missing

    def test_order_alone_is_not_a_change(self):
        now = M.now_ms()
        items = [{"id": str(i), "kind": "text", "value": "x", "pinned": i == 1, "addedAt": now + i, "updatedAt": now + i} for i in range(3)]
        self.assertFalse(M.merge_shelf_states(items, {}, [], {})[3])

    def test_remote_items_are_sanitized(self):
        now = M.now_ms()
        got = M.clean_remote_items([
            {"id": "ok", "kind": "text", "value": "hi", "addedAt": now, "updatedAt": now},
            {"id": "folder", "kind": "folder", "value": "/etc"},
            {"id": "js", "kind": "link", "value": "file:///etc/passwd", "addedAt": now, "updatedAt": now},
            {"id": "badts", "kind": "text", "value": "x", "updatedAt": "nope"},
            {"id": ["x"], "kind": "text", "value": "x"},
            "junk",
        ])
        self.assertEqual({i["id"]: i["kind"] for i in got}, {"ok": "text", "js": "text"})


class ShelfSyncProtocolTests(unittest.IsolatedAsyncioTestCase):
    async def _make_daemon(self, base_dir: str, name: str):
        d = M.ShelfSyncDaemon(
            os.path.join(base_dir, name),
            bind_host="127.0.0.1",
            port_override=0,
            enable_discovery=False,
            emit_stdout=False,
        )
        d.config["deviceName"] = name
        d.config["enabled"] = True
        events = []
        d._events_hook = events.append
        await d.start()
        return d, events

    async def test_pair_confirm_sync_files_delete_and_forget(self):
        with tempfile.TemporaryDirectory() as td:
            da, ev_a = await self._make_daemon(td, "laptop")
            db, ev_b = await self._make_daemon(td, "desktop")
            try:
                # Start pairing laptop -> desktop
                pair_task = asyncio.create_task(da.initiate_pairing("127.0.0.1", db.actual_port))
                for _ in range(80):
                    if da.pending_pair and db.pending_pair:
                        break
                    await asyncio.sleep(0.05)

                self.assertIsNotNone(da.pending_pair)
                self.assertIsNotNone(db.pending_pair)
                self.assertEqual(da.pending_pair["code"], db.pending_pair["code"])

                # Both users confirm the matching 6-digit SAS code
                res_a = await da.handle_control_cmd({"cmd": "pair_confirm", "token": da.pending_pair["token"]})
                res_b = await db.handle_control_cmd({"cmd": "pair_confirm", "token": db.pending_pair["token"]})
                self.assertTrue(res_a["ok"])
                self.assertTrue(res_b["ok"])
                self.assertTrue(await pair_task)

                self.assertIn(db.identity["deviceId"], da.peers)
                self.assertIn(da.identity["deviceId"], db.peers)

                # Add text item on laptop and binary file on desktop
                sample_file = os.path.join(td, "report.txt")
                sample_bytes = b"hello secure twindesk-style shelf sync\n" * 400
                with open(sample_file, "wb") as f:
                    f.write(sample_bytes)
                now = M.now_ms()

                self._write_shelf(da, [{
                    "id": "note-1",
                    "kind": "text",
                    "value": "synced note from laptop",
                    "label": "synced note from laptop",
                    "pinned": True,
                    "addedAt": now,
                    "updatedAt": now,
                }])
                self._write_shelf(db, [{
                    "id": "file-1",
                    "kind": "file",
                    "value": sample_file,
                    "label": "report.txt",
                    "fileName": "report.txt",
                    "pinned": False,
                    "addedAt": now + 10,
                    "updatedAt": now + 10,
                }])
                for d in (da, db):
                    await d.handle_control_cmd({"cmd": "reload"})

                ok, err = await da.sync_with_peer(db.identity["deviceId"])
                self.assertTrue(ok, err)

                # Both daemons now have both items, and laptop's copy of report.txt is verified inside synced store
                a_by_id = {it["id"]: it for it in da.items}
                b_by_id = {it["id"]: it for it in db.items}
                self.assertIn("note-1", b_by_id)
                self.assertEqual(b_by_id["note-1"]["value"], "synced note from laptop")
                self.assertIn("file-1", a_by_id)
                synced_path = a_by_id["file-1"]["value"]
                self.assertTrue(synced_path.startswith(da.synced_files_dir + os.sep))
                with open(synced_path, "rb") as f:
                    self.assertEqual(f.read(), sample_bytes)
                self.assertEqual(oct(os.stat(synced_path).st_mode & 0o777), "0o600")

                # Delete note-1 on desktop via tombstone and sync back
                self._write_shelf(db, [it for it in db.items if it["id"] != "note-1"])
                with open(os.path.join(db.sync_dir, "tombstones.json"), "w") as fh:
                    json.dump({"note-1": {"updatedAt": now + 5000, "originDevice": db.identity["deviceId"]}}, fh)
                await db.handle_control_cmd({"cmd": "reload"})
                ok, err = await db.sync_with_peer(da.identity["deviceId"])
                self.assertTrue(ok, err)
                self.assertNotIn("note-1", {it["id"] for it in da.items})

                # Forget laptop on desktop -> subsequent mTLS sync from laptop MUST be rejected
                fres = await db.handle_control_cmd({"cmd": "forget", "peerId": da.identity["deviceId"]})
                self.assertTrue(fres["ok"])
                ok, err = await da.sync_with_peer(db.identity["deviceId"])
                self.assertFalse(ok)
            finally:
                await da.stop()
                await db.stop()

    async def test_unauthenticated_and_untrusted_sync_rejected(self):
        with tempfile.TemporaryDirectory() as td:
            db, _ = await self._make_daemon(td, "desktop")
            dc, _ = await self._make_daemon(td, "rogue")
            try:
                # 1. Unauthenticated TLS client (no client cert) trying sync_state -> rejected
                pctx = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
                pctx.check_hostname = False
                pctx.verify_mode = ssl.CERT_NONE
                r, w = await asyncio.open_connection("127.0.0.1", db.actual_port, ssl=pctx)
                await M.send_msg(w, {"type": "sync_state", "items": [], "tombstones": {}})
                reply = await M.recv_msg(r, timeout=5.0)
                w.close()
                self.assertIsNotNone(reply)
                self.assertEqual(reply.get("type"), "error")
                self.assertEqual(reply.get("error"), "unauthenticated")

                # 2. Rogue peer presenting its own untrusted cert -> rejected
                dc.peers[db.identity["deviceId"]] = {
                    "id": db.identity["deviceId"],
                    "name": "desktop",
                    "fingerprint": db.identity["fingerprint"],
                    "certPem": db.identity["certPem"],
                    "host": "127.0.0.1",
                    "port": db.actual_port,
                }
                ok, _ = await dc.sync_with_peer(db.identity["deviceId"])
                self.assertFalse(ok)
            finally:
                await db.stop()
                await dc.stop()

    async def test_pairing_reject_and_commit_tamper_rejected(self):
        with tempfile.TemporaryDirectory() as td:
            da, _ = await self._make_daemon(td, "laptop")
            db, _ = await self._make_daemon(td, "desktop")
            try:
                # 1. Reject pairing on responder -> neither device stores peer
                pair_task = asyncio.create_task(da.initiate_pairing("127.0.0.1", db.actual_port))
                for _ in range(80):
                    if da.pending_pair and db.pending_pair:
                        break
                    await asyncio.sleep(0.05)
                await da.handle_control_cmd({"cmd": "pair_confirm", "token": da.pending_pair["token"]})
                await db.handle_control_cmd({"cmd": "pair_reject", "token": db.pending_pair["token"]})
                self.assertFalse(await pair_task)
                self.assertEqual(len(da.peers), 0)
                self.assertEqual(len(db.peers), 0)

                # 2. Commit tampering (sending wrong nonceA for commitA) -> rejected before prompting user
                pctx = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
                pctx.check_hostname = False
                pctx.verify_mode = ssl.CERT_NONE
                r, w = await asyncio.open_connection("127.0.0.1", db.actual_port, ssl=pctx)
                bad_commit = hashlib.sha256(b"bogus").hexdigest()
                await M.send_msg(w, {
                    "type": "pair_request",
                    "deviceId": da.identity["deviceId"],
                    "name": "attacker",
                    "port": da.actual_port,
                    "certPem": da.identity["certPem"],
                    "commitA": bad_commit,
                })
                chal = await M.recv_msg(r, timeout=5.0)
                self.assertEqual(chal.get("type"), "pair_challenge")
                await M.send_msg(w, {
                    "type": "pair_reveal",
                    "nonceA": base64.b64encode(secrets.token_bytes(32)).decode("ascii"),
                })
                err = await M.recv_msg(r, timeout=5.0)
                w.close()
                self.assertEqual(err.get("type"), "pair_error")
                self.assertEqual(err.get("error"), "commit_mismatch")
                self.assertIsNone(db.pending_pair)
            finally:
                await da.stop()
                await db.stop()

    async def test_cert_rotation_detected_as_mismatch(self):
        with tempfile.TemporaryDirectory() as td:
            da, _ = await self._make_daemon(td, "laptop")
            db, _ = await self._make_daemon(td, "desktop")
            dc, _ = await self._make_daemon(td, "impostor")
            try:
                # Pretend laptop was paired with desktop's cert, but impostor is now listening on desktop's address
                da.peers[db.identity["deviceId"]] = {
                    "id": db.identity["deviceId"],
                    "name": "desktop",
                    "fingerprint": db.identity["fingerprint"],
                    "certPem": db.identity["certPem"],
                    "host": "127.0.0.1",
                    "port": dc.actual_port,
                }
                ok, err = await da.sync_with_peer(db.identity["deviceId"])
                self.assertFalse(ok)
                self.assertIn("Certificate", err)
                self.assertIn("Certificate", da.peer_errors.get(db.identity["deviceId"], ""))
            finally:
                await da.stop()
                await db.stop()
                await dc.stop()

    async def _pair(self, da, db):
        task = asyncio.create_task(da.initiate_pairing("127.0.0.1", db.actual_port))
        while not (da.pending_pair and db.pending_pair):
            await asyncio.sleep(0.01)
        for d in (da, db):
            await d.handle_control_cmd({"cmd": "pair_confirm", "token": d.pending_pair["token"]})
        self.assertTrue(await task)
        while da.identity["deviceId"] not in db.peers:
            await asyncio.sleep(0.01)

    async def test_port_zero_is_ephemeral(self):
        with tempfile.TemporaryDirectory() as td:
            da, _ = await self._make_daemon(td, "a")
            self.assertNotEqual(da.actual_port, M.DEFAULT_PORT)
            await da.stop()

    async def test_sync_is_off_until_enabled(self):
        with tempfile.TemporaryDirectory() as td:
            d = M.ShelfSyncDaemon(os.path.join(td, "a"), bind_host="127.0.0.1", port_override=0, enable_discovery=False, emit_stdout=False)
            await d.start()
            self.assertIsNone(d.tcp_server)
            await d.stop()

    async def test_busy_port_does_not_kill_daemon(self):
        with tempfile.TemporaryDirectory() as td:
            da, _ = await self._make_daemon(td, "a")
            db = M.ShelfSyncDaemon(os.path.join(td, "b"), bind_host="127.0.0.1", port_override=da.actual_port, enable_discovery=False, emit_stdout=False)
            db.config["enabled"] = True
            await db.start()
            self.assertIsNone(db.tcp_server)
            self.assertTrue(db.status_snapshot()["error"])
            await da.stop()
            for _ in range(100):  # recovers once the old holder is gone (shell reload)
                if db.tcp_server:
                    break
                await asyncio.sleep(0.05)
            self.assertIsNotNone(db.tcp_server)
            await db.stop()

    async def test_idle_connection_does_not_block_forget(self):
        with tempfile.TemporaryDirectory() as td:
            da, _ = await self._make_daemon(td, "a")
            db, _ = await self._make_daemon(td, "b")
            await self._pair(da, db)
            pctx = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
            pctx.check_hostname = False
            pctx.verify_mode = ssl.CERT_NONE
            _, w = await asyncio.open_connection("127.0.0.1", db.actual_port, ssl=pctx)
            res = await asyncio.wait_for(db.handle_control_cmd({"cmd": "forget", "peerId": da.identity["deviceId"]}), 3)
            self.assertTrue(res["ok"])
            w.close()
            await da.stop()
            await db.stop()

    async def test_local_add_during_file_transfer_survives(self):
        with tempfile.TemporaryDirectory() as td:
            da, _ = await self._make_daemon(td, "a")
            db, _ = await self._make_daemon(td, "b")
            await self._pair(da, db)
            f = os.path.join(td, "big.bin")
            with open(f, "wb") as fh:
                fh.write(b"z" * 300_000)
            now = M.now_ms()
            db.config["autoSync"] = da.config["autoSync"] = False
            self._write_shelf(db, [{"id": "big", "kind": "file", "value": f, "label": "big.bin", "addedAt": now, "updatedAt": now}])
            await db.handle_control_cmd({"cmd": "reload"})
            real = da._fetch_file_from_peer

            async def slow(*a):
                self._write_shelf(da, [{"id": "mine", "kind": "text", "value": "typed meanwhile", "addedAt": now, "updatedAt": now}])
                await da.handle_control_cmd({"cmd": "reload"})
                return await real(*a)

            da._fetch_file_from_peer = slow
            ok, err = await da.sync_with_peer(db.identity["deviceId"])
            self.assertTrue(ok, err)
            self.assertEqual({i["id"] for i in da.items}, {"big", "mine"})
            await da.stop()
            await db.stop()

    async def test_clearing_whole_shelf_reaches_peer(self):
        # Lua encodes an empty table ambiguously ({} or []), both must read as "no items".
        for empty in ("{}", "[]"):
            with tempfile.TemporaryDirectory() as td:
                da, _ = await self._make_daemon(td, "a")
                db, _ = await self._make_daemon(td, "b")
                await self._pair(da, db)
                now = M.now_ms()
                self._write_shelf(da, [{"id": "n", "kind": "text", "value": "x", "addedAt": now, "updatedAt": now}])
                await da.handle_control_cmd({"cmd": "reload"})
                await da.sync_with_peer(db.identity["deviceId"])
                self.assertEqual(len(db.items), 1)
                with open(os.path.join(da.data_dir, "shelf.json"), "w") as fh:
                    fh.write(empty)
                with open(os.path.join(da.sync_dir, "tombstones.json"), "w") as fh:
                    json.dump({"n": {"updatedAt": now + 1, "originDevice": "a"}}, fh)
                await da.handle_control_cmd({"cmd": "reload"})
                ok, err = await da.sync_with_peer(db.identity["deviceId"])
                self.assertTrue(ok, err)
                self.assertEqual(db.items, [])
                await da.stop()
                await db.stop()

    def _write_shelf(self, d, items):
        with open(os.path.join(d.data_dir, "shelf.json"), "w") as fh:
            json.dump(items, fh)


if __name__ == "__main__":
    unittest.main()
