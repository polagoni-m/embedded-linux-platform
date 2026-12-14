// SPDX-License-Identifier: MIT
//
// telemetry-probe: wait for valid 64-byte telemetry packets on a UDP port.
// Used by the on-target health check and by tests.
//
//   telemetry-probe [--bind 127.0.0.1] [--port 47800] [--count 1] [--timeout-ms 3000]
//                   [--require-sensor] [--quiet]
// Exit status 0 when --count valid packets arrived in time (and, with
// --require-sensor, the last one carried a valid sensor sample), else 1.
#include <arpa/inet.h>
#include <netinet/in.h>
#include <poll.h>
#include <sys/socket.h>
#include <unistd.h>

#include <cstdio>
#include <string>

#include "elp/iio.hpp"
#include "elp/packet.hpp"
#include "elp/util.hpp"

int main(int argc, char** argv) {
  std::string bind_addr = "127.0.0.1";
  int port = 47800, count = 1, timeout_ms = 3000;
  bool quiet = false, require_sensor = false;
  for (int i = 1; i < argc; ++i) {
    const std::string a = argv[i];
    const bool has = i + 1 < argc;
    if (a == "--bind" && has) {
      bind_addr = argv[++i];
    } else if (a == "--port" && has) {
      if (!elp::parse_int(argv[++i], &port)) return 2;
    } else if (a == "--count" && has) {
      if (!elp::parse_int(argv[++i], &count)) return 2;
    } else if (a == "--timeout-ms" && has) {
      if (!elp::parse_int(argv[++i], &timeout_ms)) return 2;
    } else if (a == "--quiet") {
      quiet = true;
    } else if (a == "--require-sensor") {
      require_sensor = true;
    } else {
      std::fprintf(stderr, "usage: telemetry-probe [--bind A] [--port P] [--count N] [--timeout-ms T] "
                           "[--require-sensor] [--quiet]\n");
      return 2;
    }
  }
  const int fd = ::socket(AF_INET, SOCK_DGRAM | SOCK_CLOEXEC, 0);
  if (fd < 0) return 1;
  const int one = 1;
  ::setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, sizeof one);
  sockaddr_in a{};
  a.sin_family = AF_INET;
  a.sin_port = htons(static_cast<std::uint16_t>(port));
  if (::inet_pton(AF_INET, bind_addr.c_str(), &a.sin_addr) != 1 ||
      ::bind(fd, reinterpret_cast<sockaddr*>(&a), sizeof a) != 0) {
    std::perror("telemetry-probe: bind");
    return 1;
  }
  const std::uint64_t deadline = elp::mono_ns() + static_cast<std::uint64_t>(timeout_ms) * 1000000ull;
  int good = 0, bad = 0;
  elp::Sample last;
  while (good < count) {
    const std::uint64_t now = elp::mono_ns();
    if (now >= deadline) break;
    pollfd p{fd, POLLIN, 0};
    const int r = ::poll(&p, 1, static_cast<int>((deadline - now) / 1000000ull) + 1);
    if (r <= 0) continue;
    std::uint8_t buf[256];
    const ssize_t n = ::recv(fd, buf, sizeof buf, 0);
    if (n < 0) continue;
    elp::Sample s;
    if (!elp::decode(buf, static_cast<std::size_t>(n), &s)) {
      ++bad;
      continue;
    }
    ++good;
    last = s;
    if (!quiet)
      std::printf("packet seq=%u source=%u temp_c=%.4f read_us=%.1f status=0x%04x\n", s.seq, s.source_id,
                  static_cast<double>(s.x), static_cast<double>(s.y), s.status);
  }
  ::close(fd);
  std::printf("telemetry-probe: valid=%d invalid=%d\n", good, bad);
  if (good < count) return 1;
  if (require_sensor && (last.status & elp::kStatusSensorOk) == 0) return 1;
  return 0;
}
