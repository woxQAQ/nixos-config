#!/usr/bin/env python3
"""Collect FlClash / Mihomo connection telemetry and export via OTLP/HTTP.

Subscribes to Mihomo's ``/connections`` WebSocket stream, tracks per-connection
byte deltas without double-counting across restarts or long-lived flows, and
ships:
  - Low-cardinality DELTA metrics (traffic bytes, closed connections) and an
    active-connections gauge to ``<otlp>/v1/metrics`` (VictoriaMetrics).
  - High-cardinality per-connection detail records (domain, IP, process path,
    rule payload, full proxy chain, duration, additive delta bytes) to
    ``<otlp>/v1/logs`` (VictoriaLogs).
"""

from __future__ import annotations

import argparse
import asyncio
import dataclasses
import inspect
import json
import logging
import plistlib
import posixpath
import signal
import socket
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from collections import defaultdict
from datetime import UTC, datetime
from pathlib import Path
from typing import Any
from xml.parsers.expat import ExpatError

import websockets
import yaml

LOGGER = logging.getLogger("flclash-collector")
SERVICE_NAME = "flclash-collector"
SCOPE_VERSION = "0.1.0"
MAX_PENDING_LOGS = 10_000
MAX_LOGS_PER_BATCH = 500


@dataclasses.dataclass(frozen=True)
class ControllerConfig:
    address: str
    secret: str


@dataclasses.dataclass
class TrackedConnection:
    conn_id: str
    started_at: str
    started_ns: int
    first_seen_mono: float
    last_log_mono: float
    network: str
    conn_type: str
    destination_host: str
    destination_ip: str
    destination_port: str
    source_ip: str
    process_name: str
    process_path: str
    rule_type: str
    rule_payload: str
    proxy_node: str
    proxy_group: str
    proxy_chain: str
    last_upload: int
    last_download: int
    logged_upload: int
    logged_download: int

    def metric_key(self) -> tuple[str, str, str, str, str]:
        return (
            self.proxy_node,
            self.proxy_group,
            self.rule_type,
            self.process_name,
            self.network,
        )


def normalize_controller_address(raw: str | None) -> str | None:
    """Normalize Mihomo ``external-controller`` values into ``host:port``."""
    if not raw:
        return None
    addr = str(raw).strip()
    if not addr:
        return None
    for prefix in ("http://", "https://", "ws://", "wss://"):
        if addr.startswith(prefix):
            addr = addr[len(prefix) :]
            break
    addr = addr.rstrip("/")
    if not addr:
        return None
    if addr.startswith(":"):
        return f"127.0.0.1{addr}"
    if addr.startswith("0.0.0.0:"):
        return f"127.0.0.1:{addr.split(':', 1)[1]}"
    if addr.startswith("[::]:"):
        return f"[::1]:{addr.split(']:', 1)[1]}"
    return addr


def load_controller(config_path: Path) -> ControllerConfig | None:
    """Read FlClash preferences or a standalone Mihomo YAML configuration."""
    try:
        raw = config_path.read_bytes()
    except FileNotFoundError:
        return None
    except OSError as exc:
        LOGGER.warning("Failed to read %s: %s", config_path, exc)
        return None

    try:
        if config_path.suffix in (".json", ".plist"):
            # FlClash 0.9.6 clears the generated YAML controller fields and
            # sends patchClashConfig directly to the hosted core.
            decode = plistlib.loads if config_path.suffix == ".plist" else json.loads
            prefs = decode(raw)
            data = json.loads(prefs["flutter.config"])["patchClashConfig"]
            if not isinstance(data, dict) or not data.get("secret"):
                return None
        else:
            data = yaml.safe_load(raw)
    except (
        ValueError,
        TypeError,
        KeyError,
        ExpatError,
        plistlib.InvalidFileException,
        yaml.YAMLError,
    ):
        # Parser diagnostics can include credentials from the input.
        LOGGER.warning("Failed to parse controller configuration in %s", config_path)
        return None

    if not isinstance(data, dict):
        return None

    address = normalize_controller_address(data.get("external-controller"))
    if not address:
        return None
    secret_raw = data.get("secret")
    secret = "" if secret_raw is None else str(secret_raw)
    return ControllerConfig(address=address, secret=secret)


def resolve_controller(
    *,
    controller_override: str | None,
    secret_file: Path | None,
    config_file: Path | None,
) -> ControllerConfig | None:
    """Resolve Mihomo controller address and secret from overrides or config."""
    secret_override: str | None = None
    if secret_file is not None:
        try:
            secret_override = secret_file.read_text(encoding="utf-8").strip()
        except OSError as exc:
            LOGGER.warning("Failed to read secret file %s: %s", secret_file, exc)

    if controller_override:
        address = normalize_controller_address(controller_override)
        if not address:
            return None
        if secret_override is not None:
            return ControllerConfig(address=address, secret=secret_override)
        if config_file is not None:
            from_cfg = load_controller(config_file)
            if from_cfg is not None:
                return ControllerConfig(address=address, secret=from_cfg.secret)
        return ControllerConfig(address=address, secret="")

    if config_file is not None:
        from_cfg = load_controller(config_file)
        if from_cfg is None:
            return None
        if secret_override is not None:
            return ControllerConfig(address=from_cfg.address, secret=secret_override)
        return from_cfg

    return None


def parse_rfc3339_ns(value: str | None, fallback_ns: int) -> int:
    if not value:
        return fallback_ns
    try:
        text = value.strip()
        if text.endswith("Z"):
            text = text[:-1] + "+00:00"
        # Python <3.11 / nanoseconds truncation safety: trim fractional seconds to 6 digits
        if "." in text:
            dot = text.index(".")
            tz_pos = len(text)
            for marker in ("+", "-"):
                idx = text.find(marker, dot)
                if idx != -1:
                    tz_pos = min(tz_pos, idx)
            frac = text[dot + 1 : tz_pos]
            if len(frac) > 6:
                text = text[: dot + 1] + frac[:6] + text[tz_pos:]
        dt = datetime.fromisoformat(text)
        if dt.tzinfo is None:
            dt = dt.replace(tzinfo=UTC)
        return int(dt.timestamp() * 1_000_000_000)
    except ValueError:
        return fallback_ns


def format_bytes(num_bytes: int) -> str:
    value = float(max(0, num_bytes))
    for unit in ("B", "KiB", "MiB", "GiB", "TiB"):
        if value < 1024.0 or unit == "TiB":
            if unit == "B":
                return f"{int(value)} B"
            return f"{value:.1f} {unit}"
        value /= 1024.0
    return f"{num_bytes} B"


def _clean_str(value: Any, fallback: str = "") -> str:
    if value is None:
        return fallback
    text = str(value).strip()
    return text if text else fallback


def _extract_process_name(meta: dict[str, Any]) -> tuple[str, str]:
    process_path = _clean_str(meta.get("processPath"))
    process_name = _clean_str(meta.get("process"))
    if not process_name and process_path:
        process_name = posixpath.basename(process_path.replace("\\", "/"))
    return (process_name or "unknown", process_path)


def _extract_chains(raw_chains: Any) -> tuple[str, str, str]:
    if not isinstance(raw_chains, list) or not raw_chains:
        return ("unknown", "unknown", "unknown")
    chains = [_clean_str(c, "unknown") for c in raw_chains if _clean_str(c)]
    if not chains:
        return ("unknown", "unknown", "unknown")
    # Mihomo reports chains leaf-to-root: ["HK-01", "Proxy"] or ["DIRECT"].
    proxy_node = chains[0]
    proxy_group = chains[-1]
    proxy_chain = " -> ".join(reversed(chains))
    return (proxy_node, proxy_group, proxy_chain)


def _attr(key: str, value: str | int | bool) -> dict[str, Any]:
    if isinstance(value, bool):
        return {"key": key, "value": {"boolValue": value}}
    if isinstance(value, int):
        return {"key": key, "value": {"intValue": str(value)}}
    return {"key": key, "value": {"stringValue": value}}


class ConnectionTracker:
    """Tracks Mihomo /connections snapshots and produces OTLP metrics & logs."""

    def __init__(
        self,
        *,
        host_name: str,
        checkpoint_interval: float = 300.0,
        min_log_bytes: int = 0,
    ) -> None:
        self.host_name = host_name
        self.checkpoint_interval = checkpoint_interval
        self.min_log_bytes = min_log_bytes

        self.active: dict[str, TrackedConnection] = {}
        self.initialized = False

        # Pending DELTA metrics since last flush:
        # traffic_deltas[(node, group, rule, process, network, direction)] -> bytes
        self.traffic_deltas: dict[tuple[str, str, str, str, str, str], int] = (
            defaultdict(int)
        )
        # closed_deltas[(node, group, rule, process, network)] -> count
        self.closed_deltas: dict[tuple[str, str, str, str, str], int] = defaultdict(int)
        # Active connection gauge snapshot: (group, network) -> count
        self.active_counts: dict[tuple[str, str], int] = {}
        # Pending OTLP log records
        self.pending_logs: list[dict[str, Any]] = []
        self.window_start_ns: int = time.time_ns()

    def reset_connection_state(self) -> None:
        """Reset active map on WebSocket disconnect without dropping queued telemetry."""
        self.active.clear()
        self.active_counts.clear()
        self.initialized = False

    def ingest_snapshot(
        self,
        payload: dict[str, Any],
        *,
        now_ns: int | None = None,
        now_mono: float | None = None,
    ) -> None:
        now_ns = time.time_ns() if now_ns is None else now_ns
        now_mono = time.monotonic() if now_mono is None else now_mono

        raw_conns = payload.get("connections")
        if raw_conns is None:
            raw_conns = []
        if not isinstance(raw_conns, list):
            return

        seen_ids: set[str] = set()
        gauge_counts: dict[tuple[str, str], int] = defaultdict(int)

        for item in raw_conns:
            if not isinstance(item, dict):
                continue
            conn_id = _clean_str(item.get("id"))
            if not conn_id:
                continue
            seen_ids.add(conn_id)

            upload = max(0, int(item.get("upload") or 0))
            download = max(0, int(item.get("download") or 0))
            meta = (
                item.get("metadata") if isinstance(item.get("metadata"), dict) else {}
            )

            network = _clean_str(meta.get("network"), "unknown").lower()
            conn_type = _clean_str(meta.get("type"), "unknown")
            dst_ip = _clean_str(meta.get("destinationIP"))
            dst_port = _clean_str(meta.get("destinationPort"))
            dst_host = _clean_str(meta.get("host")) or dst_ip or "unknown"
            src_ip = _clean_str(meta.get("sourceIP"))
            process_name, process_path = _extract_process_name(meta)
            rule_type = _clean_str(item.get("rule"), "UNKNOWN")
            rule_payload = _clean_str(item.get("rulePayload"))
            proxy_node, proxy_group, proxy_chain = _extract_chains(item.get("chains"))

            gauge_counts[(proxy_group, network)] += 1

            existing = self.active.get(conn_id)
            if existing is None:
                started_at = _clean_str(item.get("start"))
                started_ns = parse_rfc3339_ns(started_at, now_ns)
                if not self.initialized:
                    # First snapshot after connecting: baseline pre-existing flows
                    # so restarting FlClash or the collector does not create a fake
                    # historical traffic spike.
                    base_up = upload
                    base_down = download
                else:
                    base_up = 0
                    base_down = 0

                conn = TrackedConnection(
                    conn_id=conn_id,
                    started_at=started_at,
                    started_ns=started_ns,
                    first_seen_mono=now_mono,
                    last_log_mono=now_mono,
                    network=network,
                    conn_type=conn_type,
                    destination_host=dst_host,
                    destination_ip=dst_ip,
                    destination_port=dst_port,
                    source_ip=src_ip,
                    process_name=process_name,
                    process_path=process_path,
                    rule_type=rule_type,
                    rule_payload=rule_payload,
                    proxy_node=proxy_node,
                    proxy_group=proxy_group,
                    proxy_chain=proxy_chain,
                    last_upload=base_up,
                    last_download=base_down,
                    logged_upload=base_up,
                    logged_download=base_down,
                )
                self.active[conn_id] = conn
                self._account_delta(conn, upload, download)
            else:
                # Refresh fields that can become available after initial packet/sniffing.
                if dst_host != "unknown":
                    existing.destination_host = dst_host
                if dst_ip:
                    existing.destination_ip = dst_ip
                if process_name != "unknown":
                    existing.process_name = process_name
                if process_path:
                    existing.process_path = process_path
                if proxy_node != "unknown":
                    existing.proxy_node = proxy_node
                    existing.proxy_group = proxy_group
                    existing.proxy_chain = proxy_chain
                if rule_type != "UNKNOWN":
                    existing.rule_type = rule_type
                    existing.rule_payload = rule_payload

                self._account_delta(existing, upload, download)

                if (
                    self.checkpoint_interval > 0
                    and (now_mono - existing.last_log_mono) >= self.checkpoint_interval
                ):
                    delta_up = max(0, existing.last_upload - existing.logged_upload)
                    delta_down = max(
                        0, existing.last_download - existing.logged_download
                    )
                    if (delta_up + delta_down) > 0:
                        self._enqueue_log(
                            existing,
                            event_type="checkpoint",
                            delta_up=delta_up,
                            delta_down=delta_down,
                            now_ns=now_ns,
                        )
                        existing.logged_upload = existing.last_upload
                        existing.logged_download = existing.last_download
                    existing.last_log_mono = now_mono

        # Any previously active connection absent from this snapshot has closed.
        closed_ids = [cid for cid in self.active if cid not in seen_ids]
        for cid in closed_ids:
            conn = self.active.pop(cid)
            self.closed_deltas[conn.metric_key()] += 1
            delta_up = max(0, conn.last_upload - conn.logged_upload)
            delta_down = max(0, conn.last_download - conn.logged_download)
            if (delta_up + delta_down) >= self.min_log_bytes:
                self._enqueue_log(
                    conn,
                    event_type="close",
                    delta_up=delta_up,
                    delta_down=delta_down,
                    now_ns=now_ns,
                )

        self.active_counts = dict(gauge_counts)
        self.initialized = True

    def checkpoint_all_active(self, *, now_ns: int | None = None) -> None:
        """Emit checkpoint records for active connections with unlogged bytes on shutdown."""
        now_ns = time.time_ns() if now_ns is None else now_ns
        for conn in self.active.values():
            delta_up = max(0, conn.last_upload - conn.logged_upload)
            delta_down = max(0, conn.last_download - conn.logged_download)
            if (delta_up + delta_down) > 0:
                self._enqueue_log(
                    conn,
                    event_type="checkpoint",
                    delta_up=delta_up,
                    delta_down=delta_down,
                    now_ns=now_ns,
                )
                conn.logged_upload = conn.last_upload
                conn.logged_download = conn.last_download

    def _account_delta(
        self, conn: TrackedConnection, upload: int, download: int
    ) -> None:
        delta_up = max(0, upload - conn.last_upload)
        delta_down = max(0, download - conn.last_download)
        conn.last_upload = max(conn.last_upload, upload)
        conn.last_download = max(conn.last_download, download)

        key = conn.metric_key()
        if delta_up > 0:
            self.traffic_deltas[(*key, "upload")] += delta_up
        if delta_down > 0:
            self.traffic_deltas[(*key, "download")] += delta_down

    def _enqueue_log(
        self,
        conn: TrackedConnection,
        *,
        event_type: str,
        delta_up: int,
        delta_down: int,
        now_ns: int,
    ) -> None:
        total_delta = delta_up + delta_down
        conn_total = conn.last_upload + conn.last_download
        duration_ms = max(0, (now_ns - conn.started_ns) // 1_000_000)

        target = (
            f"{conn.destination_host}:{conn.destination_port}"
            if conn.destination_port
            else conn.destination_host
        )
        rule_desc = (
            f"{conn.rule_type}:{conn.rule_payload}"
            if conn.rule_payload
            else conn.rule_type
        )
        body = (
            f"[{event_type}] {conn.process_name} -> {target} "
            f"via {conn.proxy_chain} ({rule_desc}) "
            f"↑{format_bytes(delta_up)} ↓{format_bytes(delta_down)} "
            f"{duration_ms / 1000:.1f}s"
        )

        record = {
            "timeUnixNano": str(now_ns),
            "observedTimeUnixNano": str(now_ns),
            "severityNumber": 9,
            "severityText": "INFO",
            "body": {"stringValue": body},
            "attributes": [
                _attr("event.type", event_type),
                _attr("conn.id", conn.conn_id),
                _attr("conn.type", conn.conn_type),
                _attr("network.transport", conn.network),
                _attr("destination.host", conn.destination_host),
                _attr("destination.ip", conn.destination_ip),
                _attr("destination.port", conn.destination_port),
                _attr("source.ip", conn.source_ip),
                _attr("process.name", conn.process_name),
                _attr("process.path", conn.process_path),
                _attr("rule.type", conn.rule_type),
                _attr("rule.payload", conn.rule_payload),
                _attr("proxy.node", conn.proxy_node),
                _attr("proxy.group", conn.proxy_group),
                _attr("proxy.chain", conn.proxy_chain),
                _attr("upload_bytes", delta_up),
                _attr("download_bytes", delta_down),
                _attr("total_bytes", total_delta),
                _attr("conn_upload_bytes", conn.last_upload),
                _attr("conn_download_bytes", conn.last_download),
                _attr("conn_total_bytes", conn_total),
                _attr("duration_ms", duration_ms),
            ],
        }
        if len(self.pending_logs) >= MAX_PENDING_LOGS:
            # Drop oldest records if backend is down for an extended period.
            del self.pending_logs[: len(self.pending_logs) - MAX_PENDING_LOGS + 1]
        self.pending_logs.append(record)

    def _resource(self) -> dict[str, Any]:
        return {
            "attributes": [
                _attr("service.name", SERVICE_NAME),
                _attr("host.name", self.host_name),
            ]
        }

    def drain_metrics_payload(
        self, *, now_ns: int | None = None
    ) -> dict[str, Any] | None:
        now_ns = time.time_ns() if now_ns is None else now_ns
        start_ns = self.window_start_ns
        self.window_start_ns = now_ns

        metrics: list[dict[str, Any]] = []

        if self.traffic_deltas:
            data_points = []
            for (
                node,
                group,
                rule,
                proc,
                net,
                direction,
            ), byte_count in self.traffic_deltas.items():
                if byte_count <= 0:
                    continue
                data_points.append(
                    {
                        "startTimeUnixNano": str(start_ns),
                        "timeUnixNano": str(now_ns),
                        "asInt": str(byte_count),
                        "attributes": [
                            _attr("direction", direction),
                            _attr("proxy.node", node),
                            _attr("proxy.group", group),
                            _attr("rule.type", rule),
                            _attr("process.name", proc),
                            _attr("network.transport", net),
                        ],
                    }
                )
            self.traffic_deltas.clear()
            if data_points:
                metrics.append(
                    {
                        "name": "flclash.traffic.bytes",
                        "description": "Delta bytes transferred through FlClash connections",
                        "unit": "By",
                        "sum": {
                            "dataPoints": data_points,
                            "aggregationTemporality": 1,  # DELTA
                            "isMonotonic": True,
                        },
                    }
                )

        if self.closed_deltas:
            data_points = []
            for (node, group, rule, proc, net), count in self.closed_deltas.items():
                if count <= 0:
                    continue
                data_points.append(
                    {
                        "startTimeUnixNano": str(start_ns),
                        "timeUnixNano": str(now_ns),
                        "asInt": str(count),
                        "attributes": [
                            _attr("proxy.node", node),
                            _attr("proxy.group", group),
                            _attr("rule.type", rule),
                            _attr("process.name", proc),
                            _attr("network.transport", net),
                        ],
                    }
                )
            self.closed_deltas.clear()
            if data_points:
                metrics.append(
                    {
                        "name": "flclash.connections.closed",
                        "description": "Delta count of closed FlClash connections",
                        "unit": "{connection}",
                        "sum": {
                            "dataPoints": data_points,
                            "aggregationTemporality": 1,  # DELTA
                            "isMonotonic": True,
                        },
                    }
                )

        if self.active_counts:
            data_points = [
                {
                    "timeUnixNano": str(now_ns),
                    "asInt": str(count),
                    "attributes": [
                        _attr("proxy.group", group),
                        _attr("network.transport", net),
                    ],
                }
                for (group, net), count in self.active_counts.items()
            ]
            metrics.append(
                {
                    "name": "flclash.connections.active",
                    "description": "Current active FlClash connections",
                    "unit": "{connection}",
                    "gauge": {"dataPoints": data_points},
                }
            )

        if not metrics:
            return None

        return {
            "resourceMetrics": [
                {
                    "resource": self._resource(),
                    "scopeMetrics": [
                        {
                            "scope": {"name": SERVICE_NAME, "version": SCOPE_VERSION},
                            "metrics": metrics,
                        }
                    ],
                }
            ]
        }

    def drain_logs_payloads(self) -> list[dict[str, Any]]:
        if not self.pending_logs:
            return []
        records = self.pending_logs
        self.pending_logs = []
        payloads: list[dict[str, Any]] = []
        for idx in range(0, len(records), MAX_LOGS_PER_BATCH):
            batch = records[idx : idx + MAX_LOGS_PER_BATCH]
            payloads.append(
                {
                    "resourceLogs": [
                        {
                            "resource": self._resource(),
                            "scopeLogs": [
                                {
                                    "scope": {
                                        "name": SERVICE_NAME,
                                        "version": SCOPE_VERSION,
                                    },
                                    "logRecords": batch,
                                }
                            ],
                        }
                    ]
                }
            )
        return payloads


class OtlpHttpExporter:
    """Minimal OTLP/HTTP JSON exporter bypassing system proxy env vars."""

    def __init__(self, endpoint: str, timeout: float = 5.0) -> None:
        self.base_url = endpoint.rstrip("/")
        self.timeout = timeout
        # Explicitly disable proxies so local OTLP traffic never loops back into FlClash.
        self._opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))

    def _post_sync(self, path: str, payload: dict[str, Any]) -> None:
        url = f"{self.base_url}{path}"
        body = json.dumps(payload, separators=(",", ":")).encode("utf-8")
        req = urllib.request.Request(
            url,
            data=body,
            headers={"Content-Type": "application/json"},
            method="POST",
        )
        with self._opener.open(req, timeout=self.timeout) as resp:
            if resp.status >= 300:
                raise RuntimeError(f"OTLP endpoint {url} returned HTTP {resp.status}")

    async def export_metrics(self, payload: dict[str, Any]) -> None:
        await asyncio.to_thread(self._post_sync, "/v1/metrics", payload)

    async def export_logs(self, payload: dict[str, Any]) -> None:
        await asyncio.to_thread(self._post_sync, "/v1/logs", payload)


def _ws_connect_kwargs(secret: str) -> dict[str, Any]:
    """Build websockets.connect kwargs compatible with websockets 13 and 14+."""
    params = inspect.signature(websockets.connect).parameters
    kwargs: dict[str, Any] = {
        "ping_interval": 20,
        "ping_timeout": 20,
        "max_size": 16 * 1024 * 1024,
    }
    if "proxy" in params:
        kwargs["proxy"] = None
    if secret:
        headers = {"Authorization": f"Bearer {secret}"}
        if "additional_headers" in params:
            kwargs["additional_headers"] = headers
        elif "extra_headers" in params:
            kwargs["extra_headers"] = headers
    return kwargs


async def flush_once(tracker: ConnectionTracker, exporter: OtlpHttpExporter) -> None:
    metrics_payload = tracker.drain_metrics_payload()
    if metrics_payload is not None:
        try:
            await exporter.export_metrics(metrics_payload)
        except Exception as exc:  # noqa: BLE001 - a failed flush must not stop the loop
            LOGGER.warning("Failed to export OTLP metrics: %s", exc)

    for logs_payload in tracker.drain_logs_payloads():
        try:
            await exporter.export_logs(logs_payload)
        except Exception as exc:  # noqa: BLE001 - a failed flush must not stop the loop
            LOGGER.warning("Failed to export OTLP logs: %s", exc)


async def run_collector(args: argparse.Namespace) -> None:
    tracker = ConnectionTracker(
        host_name=args.host_name,
        checkpoint_interval=args.checkpoint_interval,
        min_log_bytes=args.min_log_bytes,
    )
    exporter = OtlpHttpExporter(args.otlp_endpoint, timeout=args.export_timeout)

    stop_event = asyncio.Event()
    loop = asyncio.get_running_loop()
    for sig in (signal.SIGINT, signal.SIGTERM):
        try:
            loop.add_signal_handler(sig, stop_event.set)
        except NotImplementedError:
            pass

    async def flush_loop() -> None:
        while not stop_event.is_set():
            try:
                await asyncio.wait_for(stop_event.wait(), timeout=args.flush_interval)
            except TimeoutError:
                pass
            await flush_once(tracker, exporter)

    flush_task = asyncio.create_task(flush_loop())
    logged_waiting = False
    backoff = 2.0

    try:
        while not stop_event.is_set():
            cfg = resolve_controller(
                controller_override=args.controller,
                secret_file=args.secret_file,
                config_file=args.config_file,
            )
            if cfg is None:
                if not logged_waiting:
                    LOGGER.info(
                        "FlClash external-controller is not configured yet (config=%s); waiting...",
                        args.config_file,
                    )
                    logged_waiting = True
                try:
                    await asyncio.wait_for(stop_event.wait(), timeout=5.0)
                except TimeoutError:
                    pass
                continue

            logged_waiting = False
            url = f"ws://{cfg.address}/connections"
            kwargs = _ws_connect_kwargs(cfg.secret)
            # Also pass token query param for compatibility if header auth is altered.
            ws_url = url
            if (
                cfg.secret
                and "additional_headers" not in kwargs
                and "extra_headers" not in kwargs
            ):
                ws_url = f"{url}?{urllib.parse.urlencode({'token': cfg.secret})}"

            try:
                LOGGER.info("Connecting to Mihomo connections stream at %s", url)
                async with websockets.connect(ws_url, **kwargs) as ws:
                    backoff = 2.0
                    LOGGER.info("Connected to %s", url)
                    while not stop_event.is_set():
                        recv_task = asyncio.create_task(ws.recv())
                        stop_task = asyncio.create_task(stop_event.wait())
                        done, pending = await asyncio.wait(
                            {recv_task, stop_task},
                            return_when=asyncio.FIRST_COMPLETED,
                        )
                        for task in pending:
                            task.cancel()
                        if stop_task in done:
                            break
                        raw_msg = recv_task.result()
                        if isinstance(raw_msg, bytes):
                            raw_msg = raw_msg.decode("utf-8", errors="replace")
                        try:
                            payload = json.loads(raw_msg)
                        except json.JSONDecodeError as exc:
                            LOGGER.debug("Ignoring malformed JSON frame: %s", exc)
                            continue
                        if isinstance(payload, dict):
                            tracker.ingest_snapshot(payload)
            except asyncio.CancelledError:
                raise
            except Exception as exc:  # noqa: BLE001 - any stream failure is retried
                LOGGER.warning(
                    "Connections stream closed (%s); reconnecting in %.0fs",
                    exc,
                    backoff,
                )
                tracker.checkpoint_all_active()
                tracker.reset_connection_state()
                try:
                    await asyncio.wait_for(stop_event.wait(), timeout=backoff)
                except TimeoutError:
                    pass
                backoff = min(backoff * 2.0, 30.0)
    finally:
        stop_event.set()
        flush_task.cancel()
        try:
            await flush_task
        except asyncio.CancelledError:
            pass
        tracker.checkpoint_all_active()
        await flush_once(tracker, exporter)
        LOGGER.info("FlClash collector stopped cleanly")


def build_arg_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description="Collect FlClash / Mihomo connection telemetry and export via OTLP/HTTP.",
    )
    parser.add_argument(
        "--config-file",
        type=Path,
        default=None,
        help="FlClash preferences (JSON or plist) or Mihomo YAML with controller settings.",
    )
    parser.add_argument(
        "--controller",
        type=str,
        default=None,
        help="Explicit Mihomo external-controller address (e.g. 127.0.0.1:9090).",
    )
    parser.add_argument(
        "--secret-file",
        type=Path,
        default=None,
        help="Path to a file containing the Mihomo external-controller secret.",
    )
    parser.add_argument(
        "--otlp-endpoint",
        type=str,
        default="http://127.0.0.1:4318",
        help="Base OTLP/HTTP endpoint (default: http://127.0.0.1:4318).",
    )
    parser.add_argument(
        "--host-name",
        type=str,
        default=socket.gethostname(),
        help="Value of the OTLP host.name resource attribute.",
    )
    parser.add_argument(
        "--flush-interval",
        type=float,
        default=15.0,
        help="Seconds between OTLP metric/log flushes (default: 15).",
    )
    parser.add_argument(
        "--checkpoint-interval",
        type=float,
        default=300.0,
        help="Seconds between checkpoint logs for long-lived connections (default: 300).",
    )
    parser.add_argument(
        "--min-log-bytes",
        type=int,
        default=0,
        help="Minimum delta bytes required to emit a closed-connection log record (default: 0).",
    )
    parser.add_argument(
        "--export-timeout",
        type=float,
        default=5.0,
        help="HTTP timeout in seconds when pushing to otelcol (default: 5).",
    )
    parser.add_argument(
        "--log-level",
        type=str,
        default="INFO",
        choices=("DEBUG", "INFO", "WARNING", "ERROR"),
        help="Collector log verbosity (default: INFO).",
    )
    return parser


def main(argv: list[str] | None = None) -> int:
    parser = build_arg_parser()
    args = parser.parse_args(argv)
    logging.basicConfig(
        level=getattr(logging, args.log_level),
        format="%(asctime)s %(levelname)s %(name)s: %(message)s",
    )
    if args.config_file is None and not args.controller:
        parser.error("either --config-file or --controller must be provided")
    asyncio.run(run_collector(args))
    return 0


if __name__ == "__main__":
    sys.exit(main())
