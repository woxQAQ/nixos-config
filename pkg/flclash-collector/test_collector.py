"""Tests for flclash_collector."""

from __future__ import annotations

import asyncio
import http.server
import json
import plistlib
import sys
import tempfile
import threading
import unittest
from pathlib import Path

import flclash_collector as fc
from websockets.asyncio.server import serve


def _make_conn(
    conn_id: str,
    *,
    upload: int = 0,
    download: int = 0,
    host: str = "example.com",
    dst_ip: str = "93.184.216.34",
    dst_port: str = "443",
    process: str = "chrome",
    process_path: str = "/usr/bin/chrome",
    rule: str = "DOMAIN-SUFFIX",
    rule_payload: str = "example.com",
    chains: list[str] | None = None,
    network: str = "tcp",
    start: str = "2026-12-07T10:00:00.000000000Z",
) -> dict:
    return {
        "id": conn_id,
        "upload": upload,
        "download": download,
        "start": start,
        "rule": rule,
        "rulePayload": rule_payload,
        "chains": ["HK-01", "Proxy"] if chains is None else chains,
        "metadata": {
            "network": network,
            "type": "TUN",
            "sourceIP": "198.18.0.1",
            "destinationIP": dst_ip,
            "destinationPort": dst_port,
            "host": host,
            "process": process,
            "processPath": process_path,
        },
    }


def _attrs_to_dict(attrs: list[dict]) -> dict[str, object]:
    out: dict[str, object] = {}
    for item in attrs:
        val = item["value"]
        if "stringValue" in val:
            out[item["key"]] = val["stringValue"]
        elif "intValue" in val:
            out[item["key"]] = int(val["intValue"])
        elif "boolValue" in val:
            out[item["key"]] = val["boolValue"]
    return out


class TestConfigDiscovery(unittest.TestCase):
    def test_normalize_addresses(self) -> None:
        self.assertIsNone(fc.normalize_controller_address(""))
        self.assertIsNone(fc.normalize_controller_address(None))
        self.assertEqual(fc.normalize_controller_address(":9090"), "127.0.0.1:9090")
        self.assertEqual(
            fc.normalize_controller_address("0.0.0.0:9090"), "127.0.0.1:9090"
        )
        self.assertEqual(fc.normalize_controller_address("[::]:9090"), "[::1]:9090")
        self.assertEqual(
            fc.normalize_controller_address("http://127.0.0.1:9090/"),
            "127.0.0.1:9090",
        )

    def test_load_controller_from_yaml(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            cfg_path = Path(tmp) / "config.yaml"
            cfg_path.write_text(
                'external-controller: ""\nsecret: ""\n', encoding="utf-8"
            )
            self.assertIsNone(fc.load_controller(cfg_path))

            cfg_path.write_text(
                'external-controller: "0.0.0.0:9090"\nsecret: "s3cr3t"\n',
                encoding="utf-8",
            )
            cfg = fc.load_controller(cfg_path)
            self.assertEqual(cfg, fc.ControllerConfig("127.0.0.1:9090", "s3cr3t"))

    def test_resolve_controller_overrides(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            secret_path = Path(tmp) / "secret"
            secret_path.write_text("file-secret\n", encoding="utf-8")
            cfg = fc.resolve_controller(
                controller_override="127.0.0.1:9091",
                secret_file=secret_path,
                config_file=None,
            )
            self.assertEqual(cfg, fc.ControllerConfig("127.0.0.1:9091", "file-secret"))


class TestFlClashPreferences(unittest.IsolatedAsyncioTestCase):
    async def test_collector_authenticates_with_hosted_core(self) -> None:
        requests = asyncio.Queue()

        async def handle(ws):
            request = ws.request
            await requests.put((request.path, request.headers.get("Authorization")))
            await ws.wait_closed()

        async with serve(handle, "127.0.0.1", 0) as server:
            port = server.sockets[0].getsockname()[1]
            patch = {"external-controller": f"127.0.0.1:{port}", "secret": "test-key"}
            prefs = {"flutter.config": json.dumps({"patchClashConfig": patch})}
            plist = plistlib.dumps(prefs, fmt=plistlib.FMT_BINARY)
            for filename, contents in (
                ("shared_preferences.json", json.dumps(prefs).encode()),
                ("com.follow.clash.plist", plist),
            ):
                with (
                    self.subTest(filename=filename),
                    tempfile.TemporaryDirectory() as tmp,
                ):
                    path = Path(tmp) / filename
                    path.write_bytes(contents)
                    proc = await asyncio.create_subprocess_exec(
                        sys.executable,
                        fc.__file__,
                        "--config-file",
                        str(path),
                        "--log-level",
                        "WARNING",
                    )
                    try:
                        request = await asyncio.wait_for(requests.get(), timeout=5)
                        self.assertEqual(request, ("/connections", "Bearer test-key"))
                    finally:
                        if proc.returncode is None:
                            proc.terminate()
                        await proc.wait()


class TestConnectionTracker(unittest.TestCase):
    def test_startup_baseline_and_incremental_deltas(self) -> None:
        tracker = fc.ConnectionTracker(host_name="woxQAQ", checkpoint_interval=300.0)
        t0 = 1_765_101_600_000_000_000

        # Snapshot 1 (startup): pre-existing connection already has 1000/5000 bytes.
        # Should baseline without emitting a fake spike.
        tracker.ingest_snapshot(
            {"connections": [_make_conn("c1", upload=1000, download=5000)]},
            now_ns=t0,
            now_mono=10.0,
        )
        metrics1 = tracker.drain_metrics_payload(now_ns=t0)
        assert metrics1 is not None
        names1 = [
            m["name"]
            for m in metrics1["resourceMetrics"][0]["scopeMetrics"][0]["metrics"]
        ]
        self.assertEqual(names1, ["flclash.connections.active"])
        self.assertEqual(tracker.drain_logs_payloads(), [])

        # Snapshot 2: c1 grows by +200/+800, new connection c2 starts with 50/300.
        tracker.ingest_snapshot(
            {
                "connections": [
                    _make_conn("c1", upload=1200, download=5800),
                    _make_conn(
                        "c2",
                        upload=50,
                        download=300,
                        host="github.com",
                        chains=["DIRECT"],
                        rule="MATCH",
                        rule_payload="",
                        process="git",
                    ),
                ]
            },
            now_ns=t0 + 1_000_000_000,
            now_mono=11.0,
        )
        metrics2 = tracker.drain_metrics_payload(now_ns=t0 + 1_000_000_000)
        assert metrics2 is not None
        metric_map = {
            m["name"]: m
            for m in metrics2["resourceMetrics"][0]["scopeMetrics"][0]["metrics"]
        }
        traffic_pts = metric_map["flclash.traffic.bytes"]["sum"]["dataPoints"]
        by_dir_proc = {
            (
                _attrs_to_dict(pt["attributes"])["process.name"],
                _attrs_to_dict(pt["attributes"])["direction"],
            ): int(pt["asInt"])
            for pt in traffic_pts
        }
        self.assertEqual(by_dir_proc[("chrome", "upload")], 200)
        self.assertEqual(by_dir_proc[("chrome", "download")], 800)
        self.assertEqual(by_dir_proc[("git", "upload")], 50)
        self.assertEqual(by_dir_proc[("git", "download")], 300)

        # Snapshot 3: c2 closes; should emit closed metric and close log record.
        tracker.ingest_snapshot(
            {"connections": [_make_conn("c1", upload=1200, download=5800)]},
            now_ns=t0 + 2_000_000_000,
            now_mono=12.0,
        )
        logs = tracker.drain_logs_payloads()
        self.assertEqual(len(logs), 1)
        recs = logs[0]["resourceLogs"][0]["scopeLogs"][0]["logRecords"]
        self.assertEqual(len(recs), 1)
        attrs = _attrs_to_dict(recs[0]["attributes"])
        self.assertEqual(attrs["event.type"], "close")
        self.assertEqual(attrs["destination.host"], "github.com")
        self.assertEqual(attrs["proxy.node"], "DIRECT")
        self.assertEqual(attrs["proxy.group"], "DIRECT")
        self.assertEqual(attrs["proxy.chain"], "DIRECT")
        self.assertEqual(attrs["upload_bytes"], 50)
        self.assertEqual(attrs["download_bytes"], 300)
        self.assertEqual(attrs["total_bytes"], 350)

        metrics3 = tracker.drain_metrics_payload(now_ns=t0 + 2_000_000_000)
        assert metrics3 is not None
        metric_map3 = {
            m["name"]: m
            for m in metrics3["resourceMetrics"][0]["scopeMetrics"][0]["metrics"]
        }
        closed_pts = metric_map3["flclash.connections.closed"]["sum"]["dataPoints"]
        self.assertEqual(len(closed_pts), 1)
        self.assertEqual(int(closed_pts[0]["asInt"]), 1)

    def test_long_lived_checkpoint_is_additive_without_double_counting(self) -> None:
        tracker = fc.ConnectionTracker(host_name="woxQAQ", checkpoint_interval=60.0)
        t0 = 1_765_101_600_000_000_000

        # Empty initial snapshot to mark initialized.
        tracker.ingest_snapshot({"connections": []}, now_ns=t0, now_mono=0.0)

        # Connection opens at mono=1s with 100/500.
        tracker.ingest_snapshot(
            {"connections": [_make_conn("long1", upload=100, download=500)]},
            now_ns=t0 + 1_000_000_000,
            now_mono=1.0,
        )
        # 61s later, total is 300/1500 -> checkpoint should log delta 300/1500.
        tracker.ingest_snapshot(
            {"connections": [_make_conn("long1", upload=300, download=1500)]},
            now_ns=t0 + 62_000_000_000,
            now_mono=62.0,
        )
        # 10s later, grows to 450/2000 then closes -> close log should carry ONLY delta 150/500!
        tracker.ingest_snapshot(
            {"connections": [_make_conn("long1", upload=450, download=2000)]},
            now_ns=t0 + 70_000_000_000,
            now_mono=70.0,
        )
        tracker.ingest_snapshot(
            {"connections": []},
            now_ns=t0 + 72_000_000_000,
            now_mono=72.0,
        )

        logs = tracker.drain_logs_payloads()
        recs = logs[0]["resourceLogs"][0]["scopeLogs"][0]["logRecords"]
        self.assertEqual(len(recs), 2)

        first = _attrs_to_dict(recs[0]["attributes"])
        second = _attrs_to_dict(recs[1]["attributes"])
        self.assertEqual(first["event.type"], "checkpoint")
        self.assertEqual(first["upload_bytes"], 300)
        self.assertEqual(first["download_bytes"], 1500)
        self.assertEqual(second["event.type"], "close")
        self.assertEqual(second["upload_bytes"], 150)
        self.assertEqual(second["download_bytes"], 500)
        # Additive sum across checkpoint + close equals exact connection lifetime total.
        self.assertEqual(first["upload_bytes"] + second["upload_bytes"], 450)
        self.assertEqual(first["download_bytes"] + second["download_bytes"], 2000)
        self.assertEqual(second["conn_total_bytes"], 2450)

    def test_chains_order_and_ip_fallback(self) -> None:
        tracker = fc.ConnectionTracker(host_name="woxQAQ")
        t0 = 1_765_101_600_000_000_000
        tracker.ingest_snapshot({"connections": []}, now_ns=t0, now_mono=0.0)
        tracker.ingest_snapshot(
            {
                "connections": [
                    _make_conn(
                        "c_ip",
                        upload=10,
                        download=20,
                        host="",
                        dst_ip="1.1.1.1",
                        process="",
                        process_path="/nix/store/abc-curl/bin/curl",
                        chains=["JP-02", "Auto", "Proxy"],
                    )
                ]
            },
            now_ns=t0 + 1_000_000_000,
            now_mono=1.0,
        )
        tracker.ingest_snapshot(
            {"connections": []}, now_ns=t0 + 2_000_000_000, now_mono=2.0
        )

        recs = tracker.drain_logs_payloads()[0]["resourceLogs"][0]["scopeLogs"][0][
            "logRecords"
        ]
        attrs = _attrs_to_dict(recs[0]["attributes"])
        self.assertEqual(attrs["destination.host"], "1.1.1.1")
        self.assertEqual(attrs["process.name"], "curl")
        self.assertEqual(attrs["proxy.node"], "JP-02")
        self.assertEqual(attrs["proxy.group"], "Proxy")
        self.assertEqual(attrs["proxy.chain"], "Proxy -> Auto -> JP-02")


class TestOtlpHttpExporter(unittest.TestCase):
    def test_posts_json_to_expected_paths(self) -> None:
        received: list[tuple[str, dict]] = []

        class Handler(http.server.BaseHTTPRequestHandler):
            def do_POST(self) -> None:
                length = int(self.headers.get("Content-Length", "0"))
                body = json.loads(self.rfile.read(length).decode("utf-8"))
                received.append((self.path, body))
                self.send_response(200)
                self.end_headers()

            def log_message(self, format: str, *args: object) -> None:
                pass

        server = http.server.HTTPServer(("127.0.0.1", 0), Handler)
        port = server.server_address[1]
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            exporter = fc.OtlpHttpExporter(f"http://127.0.0.1:{port}")
            exporter._post_sync("/v1/metrics", {"resourceMetrics": []})
            exporter._post_sync("/v1/logs", {"resourceLogs": []})
        finally:
            server.shutdown()
            server.server_close()

        self.assertEqual(
            received,
            [
                ("/v1/metrics", {"resourceMetrics": []}),
                ("/v1/logs", {"resourceLogs": []}),
            ],
        )


if __name__ == "__main__":
    unittest.main()
