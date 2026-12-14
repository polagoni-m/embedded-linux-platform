// SPDX-License-Identifier: MIT
//
// telemetryd: sample an IIO temperature channel at a fixed rate and publish
// each sample as one 64-byte UDP datagram (robot-telemetry-net wire format).
//
//   telemetryd [--iio-name tmp105 | --iio-dir DIR] [--sysfs-root /sys/bus/iio/devices]
//              [--dest 127.0.0.1:47800] [--rate 10] [--source-id 1] [--count N]
//              [--no-sensor-ok] [--wait-sensor SEC] [--ready-file PATH] [--kmsg]
//   telemetryd --selftest
#include <arpa/inet.h>
#include <fcntl.h>
#include <netinet/in.h>
#include <signal.h>
#include <sys/socket.h>
#include <unistd.h>

#include <cerrno>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <optional>
#include <string>

#include "elp/iio.hpp"
#include "elp/packet.hpp"
#include "elp/util.hpp"

namespace {

volatile sig_atomic_t g_stop = 0;
void on_signal(int) { g_stop = 1; }

struct Options {
  std::string iio_name = "tmp105";
  std::string iio_dir;
  std::string sysfs_root = "/sys/bus/iio/devices";
  std::string dest = "127.0.0.1:47800";
  double rate_hz = 10.0;
  std::uint32_t source_id = 1;
  std::uint64_t count = 0;  // 0 = run until signalled
  bool no_sensor_ok = false;
  int wait_sensor_s = 5;
  std::string ready_file;
  bool kmsg = false;
};

void usage() {
  std::fprintf(stderr,
               "usage: telemetryd [--iio-name NAME | --iio-dir DIR] [--sysfs-root DIR]\n"
               "                  [--dest HOST:PORT] [--rate HZ] [--source-id N] [--count N]\n"
               "                  [--no-sensor-ok] [--wait-sensor SEC] [--ready-file PATH] [--kmsg]\n"
               "       telemetryd --selftest\n");
}

void log_line(const Options& o, const char* msg) {
  std::fprintf(stderr, "telemetryd: %s\n", msg);
  if (o.kmsg) {
    // Lands in the kernel log with a kernel timestamp, so boot-time scripts
    // can see when the daemon became ready relative to kernel start.
    const int fd = ::open("/dev/kmsg", O_WRONLY | O_CLOEXEC);
    if (fd >= 0) {
      char line[256];
      const int n = std::snprintf(line, sizeof line, "<6>telemetryd: %s\n", msg);
      if (n > 0) (void)!::write(fd, line, static_cast<std::size_t>(n));
      ::close(fd);
    }
  }
}

int selftest() {
  const char* check = "123456789";
  if (elp::crc32(check, 9) != 0xCBF43926u) {
    std::fprintf(stderr, "selftest: crc32 check value mismatch\n");
    return 1;
  }
  elp::Sample s;
  s.source_id = 7;
  s.seq = 42;
  s.x = 21.5F;
  s.status = elp::kStatusSensorOk;
  const auto p = elp::encode(s);
  elp::Sample d;
  if (!elp::decode(p.data(), p.size(), &d) || d.seq != 42 || d.x != 21.5F) {
    std::fprintf(stderr, "selftest: encode/decode round trip failed\n");
    return 1;
  }
  std::printf("selftest ok\n");
  return 0;
}

bool parse_args(int argc, char** argv, Options* o, bool* want_selftest) {
  for (int i = 1; i < argc; ++i) {
    const std::string a = argv[i];
    auto next = [&](std::string* v) {
      if (i + 1 >= argc) return false;
      *v = argv[++i];
      return true;
    };
    std::string v;
    int n = 0;
    if (a == "--selftest") {
      *want_selftest = true;
    } else if (a == "--iio-name") {
      if (!next(&o->iio_name)) return false;
    } else if (a == "--iio-dir") {
      if (!next(&o->iio_dir)) return false;
    } else if (a == "--sysfs-root") {
      if (!next(&o->sysfs_root)) return false;
    } else if (a == "--dest") {
      if (!next(&o->dest)) return false;
    } else if (a == "--rate") {
      if (!next(&v) || !elp::parse_double(v, &o->rate_hz) || o->rate_hz <= 0 || o->rate_hz > 10000)
        return false;
    } else if (a == "--source-id") {
      if (!next(&v) || !elp::parse_int(v, &n) || n < 0) return false;
      o->source_id = static_cast<std::uint32_t>(n);
    } else if (a == "--count") {
      if (!next(&v) || !elp::parse_int(v, &n) || n < 0) return false;
      o->count = static_cast<std::uint64_t>(n);
    } else if (a == "--wait-sensor") {
      if (!next(&v) || !elp::parse_int(v, &o->wait_sensor_s) || o->wait_sensor_s < 0) return false;
    } else if (a == "--ready-file") {
      if (!next(&o->ready_file)) return false;
    } else if (a == "--no-sensor-ok") {
      o->no_sensor_ok = true;
    } else if (a == "--kmsg") {
      o->kmsg = true;
    } else {
      return false;
    }
  }
  return true;
}

bool try_open_sensor(const Options& o, elp::IioTempSensor* sensor, std::string* err) {
  std::string dir = o.iio_dir;
  if (dir.empty()) {
    const auto found = elp::find_iio_device(o.sysfs_root, o.iio_name);
    if (!found) {
      *err = "no IIO device named '" + o.iio_name + "' under " + o.sysfs_root;
      return false;
    }
    dir = *found;
  }
  return sensor->open(dir, err);
}

void sleep_until(std::uint64_t t_ns) {
  timespec ts{};
  ts.tv_sec = static_cast<time_t>(t_ns / 1000000000ull);
  ts.tv_nsec = static_cast<long>(t_ns % 1000000000ull);
  while (::clock_nanosleep(CLOCK_MONOTONIC, TIMER_ABSTIME, &ts, nullptr) == EINTR) {
    if (g_stop) return;
  }
}

}  // namespace

int main(int argc, char** argv) {
  Options o;
  bool want_selftest = false;
  if (!parse_args(argc, argv, &o, &want_selftest)) {
    usage();
    return 2;
  }
  if (want_selftest) return selftest();

  struct sigaction sa {};
  sa.sa_handler = on_signal;
  sigemptyset(&sa.sa_mask);
  ::sigaction(SIGTERM, &sa, nullptr);
  ::sigaction(SIGINT, &sa, nullptr);

  std::string host;
  std::uint16_t port = 0;
  sockaddr_in dst{};
  dst.sin_family = AF_INET;
  if (!elp::split_host_port(o.dest, &host, &port) || ::inet_pton(AF_INET, host.c_str(), &dst.sin_addr) != 1) {
    std::fprintf(stderr, "telemetryd: bad --dest '%s' (want IPv4:port)\n", o.dest.c_str());
    return 2;
  }
  dst.sin_port = htons(port);
  const int sock = ::socket(AF_INET, SOCK_DGRAM | SOCK_CLOEXEC, 0);
  if (sock < 0) {
    std::perror("telemetryd: socket");
    return 1;
  }

  elp::IioTempSensor sensor;
  std::string err;
  const std::uint64_t wait_until = elp::mono_ns() + static_cast<std::uint64_t>(o.wait_sensor_s) * 1000000000ull;
  while (!try_open_sensor(o, &sensor, &err)) {
    if (g_stop) return 0;
    if (elp::mono_ns() >= wait_until) break;
    ::usleep(100000);
  }
  if (!sensor.is_open()) {
    if (!o.no_sensor_ok) {
      std::fprintf(stderr, "telemetryd: %s\n", err.c_str());
      return 1;
    }
    std::fprintf(stderr, "telemetryd: %s; sending heartbeats (status NO_SENSOR)\n", err.c_str());
  } else {
    char msg[200];
    std::snprintf(msg, sizeof msg, "sensor %s scale %.4f mdegC/count", sensor.dir().c_str(), sensor.scale());
    log_line(o, msg);
  }

  const auto period_ns = static_cast<std::uint64_t>(std::llround(1e9 / o.rate_hz));
  std::uint64_t next = elp::mono_ns();
  std::uint64_t last_probe = 0;
  std::uint32_t seq = 0;
  std::uint64_t sent = 0, send_errors = 0, read_errors = 0;
  bool ready = false;

  while (!g_stop) {
    elp::Sample s;
    s.source_id = o.source_id;
    if (!sensor.is_open() && elp::mono_ns() - last_probe > 1000000000ull) {
      last_probe = elp::mono_ns();
      if (try_open_sensor(o, &sensor, &err)) log_line(o, "sensor appeared");
    }
    if (sensor.is_open()) {
      int raw = 0;
      int errnum = 0;
      const std::uint64_t t0 = elp::mono_ns();
      const bool ok = sensor.read_raw(&raw, &errnum);
      const std::uint64_t t1 = elp::mono_ns();
      if (ok) {
        s.x = static_cast<float>(sensor.to_celsius(raw));
        s.y = static_cast<float>(static_cast<double>(t1 - t0) / 1000.0);
        s.status = elp::kStatusSensorOk;
      } else {
        ++read_errors;
        s.x = NAN;
        s.status = elp::kStatusReadError;
        if (read_errors <= 5 || read_errors % 100 == 0)
          std::fprintf(stderr, "telemetryd: read failed: %s (errors=%llu)\n", std::strerror(errnum),
                       static_cast<unsigned long long>(read_errors));
        if (errnum == ENODEV || errnum == ENOENT) sensor.close();  // device unbound; re-probe later
      }
    } else {
      s.x = NAN;
      s.status = elp::kStatusNoSensor;
    }
    s.seq = seq++;
    s.t_send_ns = elp::mono_ns();
    const auto pkt = elp::encode(s);
    const ssize_t n = ::sendto(sock, pkt.data(), pkt.size(), 0, reinterpret_cast<const sockaddr*>(&dst), sizeof dst);
    if (n == static_cast<ssize_t>(pkt.size())) {
      ++sent;
      if (!ready) {
        ready = true;
        log_line(o, "ready (first packet sent)");
        if (!o.ready_file.empty()) {
          const int fd = ::open(o.ready_file.c_str(), O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0644);
          if (fd >= 0) ::close(fd);
        }
      }
    } else {
      ++send_errors;
    }
    if (o.count != 0 && sent >= o.count) break;
    next += period_ns;
    const std::uint64_t now = elp::mono_ns();
    if (next < now) next = now;  // overran: do not try to catch up with a burst
    sleep_until(next);
  }

  std::fprintf(stderr, "telemetryd: exit sent=%llu send_errors=%llu read_errors=%llu\n",
               static_cast<unsigned long long>(sent), static_cast<unsigned long long>(send_errors),
               static_cast<unsigned long long>(read_errors));
  ::close(sock);
  return 0;
}
