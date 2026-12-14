# SPDX-License-Identifier: MIT
"""End-to-end tests on the QEMU vexpress-a9 sensor target.

One boot per module: QEMU tmp105 model -> i2c-versatile -> elp_tmp105 (IIO)
-> telemetryd -> UDP (guest 10.0.2.2:47800 == host 127.0.0.1:47800).
The temperature is driven from the host through QMP (qom-set on the tmp105
model), so every check compares against a value the test chose.
"""
from __future__ import annotations

import os
import re
import sys
import tempfile
import time
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from elpqemu import RESULTS, REPO, Console, Qmp, udp_listener  # noqa: E402
from telemetry_packet import STATUS_READ_ERROR, STATUS_SENSOR_OK, decode  # noqa: E402

OUT = RESULTS / "vexpress"
PORT = 47800
IIO = "/sys/bus/iio/devices/iio:device0"


@pytest.fixture(scope="module")
def vm():
    qmp_path = os.path.join(tempfile.mkdtemp(prefix="elpqmp"), "qmp.sock")
    con = Console(f"{REPO}/scripts/run_vexpress.sh --qmp {qmp_path}", OUT / "console_sensor_tests.log")
    sock = udp_listener(PORT)  # bind before the daemon starts sending
    try:
        con.expect(r"telemetryd: ready", timeout=120)
        con.login()
        qmp = Qmp(qmp_path)
        yield con, qmp, sock
        qmp.close()
    finally:
        sock.close()
        con.close()


def set_temp_mdeg(qmp: Qmp, mdeg: int):
    qmp.cmd("qom-set", path="/machine/peripheral/tmp0", property="temperature", value=mdeg)


def read_raw(con: Console) -> int:
    return int(con.check(f"cat {IIO}/in_temp_raw"))


def recv_packets(sock, n: int, timeout: float = 5.0):
    pkts = []
    deadline = time.monotonic() + timeout
    while len(pkts) < n and time.monotonic() < deadline:
        try:
            data, _ = sock.recvfrom(256)
        except TimeoutError:
            continue
        pkts.append(decode(data))
    return pkts


def drain(sock):
    sock.settimeout(0.05)
    try:
        while True:
            sock.recvfrom(256)
    except TimeoutError:
        pass
    finally:
        sock.settimeout(0.5)


def test_driver_probed(vm):
    con, _, _ = vm
    out = con.check("dmesg | grep elp_tmp105")
    assert re.search(r"elp_tmp105 0-0048: TMP105 at 0x48 registered as iio:device0, 12-bit", out), out
    assert con.check(f"cat {IIO}/name") == "tmp105"
    assert con.check(f"cat {IIO}/label") == "board-temp"
    assert con.check(f"cat {IIO}/in_temp_scale") == "62.500000"
    assert con.check("cat /sys/module/elp_tmp105/initstate") == "live"
    assert con.check("basename $(readlink /sys/bus/i2c/devices/0-0048/driver)") == "elp_tmp105"


def test_device_tree_node(vm):
    con, _, _ = vm
    base = "/proc/device-tree/bus@40000000/motherboard-bus@40000000/iofpga@7,00000000/i2c@16000/temperature-sensor@48"
    assert con.check(f"cat {base}/compatible").strip("\x00") == "ti,tmp105"
    assert con.check(f"basename $(readlink /sys/bus/i2c/devices/0-0048/of_node)") == "temperature-sensor@48"


@pytest.mark.parametrize("mdeg,raw", [(25000, 400), (42500, 680), (-10250, -164), (0, 0), (125000, 2000), (-55000, -880)])
def test_temperature_follows_qemu_model(vm, mdeg, raw):
    con, qmp, _ = vm
    set_temp_mdeg(qmp, mdeg)
    assert read_raw(con) == raw


def test_resolution_attribute(vm):
    con, qmp, _ = vm
    set_temp_mdeg(qmp, 25200)  # QEMU stores 25200*256/1000 = 6451 -> 403 counts at 12 bit
    assert con.check(f"cat {IIO}/in_temp_resolution_bits") == "12"
    assert con.check(f"cat {IIO}/in_temp_resolution_bits_available") == "9 10 11 12"
    assert read_raw(con) == 403
    con.check(f"echo 9 > {IIO}/in_temp_resolution_bits")
    assert con.check(f"cat {IIO}/in_temp_resolution_bits") == "9"
    assert read_raw(con) == 400  # 9-bit: 0.5 degC steps -> 25.0 degC
    rc, _ = con.run(f"echo 13 > {IIO}/in_temp_resolution_bits")
    assert rc != 0
    rc, _ = con.run(f"echo abc > {IIO}/in_temp_resolution_bits")
    assert rc != 0
    con.check(f"echo 12 > {IIO}/in_temp_resolution_bits")
    assert read_raw(con) == 403


def test_udp_telemetry_matches_sensor(vm):
    con, qmp, sock = vm
    set_temp_mdeg(qmp, 31500)
    time.sleep(0.5)
    drain(sock)
    pkts = recv_packets(sock, 10)
    assert len(pkts) == 10, "expected 10 packets at 10 Hz within 5 s"
    for p in pkts:
        assert p.status & STATUS_SENSOR_OK
        assert p.temp_c == pytest.approx(31.5)
        assert p.read_us > 0
    seqs = [p.seq for p in pkts]
    assert seqs == list(range(seqs[0], seqs[0] + 10)), f"gap or reorder: {seqs}"
    (OUT / "udp_sample.txt").write_text("\n".join(repr(p) for p in pkts) + "\n")


def test_unbind_rebind_daemon_recovers(vm):
    """remove() path: unbinding the driver puts the sensor in shutdown, the
    daemon reports read errors, then picks the device up again after rebind."""
    con, qmp, sock = vm
    set_temp_mdeg(qmp, 20000)
    con.check("echo 0-0048 > /sys/bus/i2c/drivers/elp_tmp105/unbind")
    assert "removed, sensor in shutdown mode" in con.check("dmesg | tail -n 5")
    assert con.run(f"test -e {IIO}")[0] != 0
    time.sleep(0.5)
    drain(sock)
    pkts = recv_packets(sock, 3)
    assert pkts and all(not (p.status & STATUS_SENSOR_OK) for p in pkts)
    con.check("echo 0-0048 > /sys/bus/i2c/drivers/elp_tmp105/bind")
    assert read_raw(con) == 320
    deadline = time.monotonic() + 6
    ok = None
    while time.monotonic() < deadline and ok is None:
        for p in recv_packets(sock, 5, timeout=1.0):
            if p.status & STATUS_SENSOR_OK:
                ok = p
    assert ok is not None and ok.temp_c == pytest.approx(20.0)
    assert "sensor appeared" in con.check("cat /var/log/telemetryd.log")
    _ = STATUS_READ_ERROR


def test_probe_fails_cleanly_without_device(vm):
    """Error path: instantiate a client at an address with nothing behind it."""
    con, _, _ = vm
    con.check("echo tmp105 0x49 > /sys/bus/i2c/devices/i2c-0/new_device")
    out = con.check("dmesg | grep 0-0049")
    assert "no response at 0x49" in out, out
    assert con.run("test -e /sys/bus/i2c/drivers/elp_tmp105/0-0049")[0] != 0
    con.check("echo 0x49 > /sys/bus/i2c/devices/i2c-0/delete_device")


def test_module_unload_reload(vm):
    con, qmp, _ = vm
    con.check("/etc/init.d/S60telemetryd stop")
    con.check("rmmod elp_tmp105")
    assert con.run("test -e /sys/bus/iio/devices/iio:device0")[0] != 0
    con.check("modprobe elp_tmp105")
    set_temp_mdeg(qmp, 22000)
    assert read_raw(con) == 352
    con.check("/etc/init.d/S60telemetryd start")


def test_read_latency(vm):
    """p50/p99 of one userspace read of in_temp_raw (full I2C transaction each)."""
    con, _, _ = vm
    con.check("/etc/init.d/S60telemetryd stop")  # measure the read path alone
    lines = []
    for mode, n in (("pread", 2000), ("open", 1000)):
        out = con.check(f"iio-latency --mode {mode} --n {n} --warmup 50", timeout=600)
        lines.append(out.splitlines()[-1])
        m = re.search(r"p50_us=([\d.]+).*p99_us=([\d.]+)", out)
        assert m and float(m.group(1)) > 0
    con.check("/etc/init.d/S60telemetryd start")
    uname = con.check("uname -r")
    (RESULTS / "driver").mkdir(parents=True, exist_ok=True)
    (RESULTS / "driver" / "read_latency.txt").write_text(
        "# iio-latency on QEMU vexpress-a9 (TCG), kernel " + uname + ", telemetryd stopped during the measurement\n"
        + "\n".join(lines) + "\n"
    )
