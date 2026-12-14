// SPDX-License-Identifier: MIT
#pragma once

#include <time.h>

#include <cstdint>
#include <string>

namespace elp {

inline std::uint64_t mono_ns() {
  timespec ts{};
  ::clock_gettime(CLOCK_MONOTONIC, &ts);
  return static_cast<std::uint64_t>(ts.tv_sec) * 1000000000ull + static_cast<std::uint64_t>(ts.tv_nsec);
}

/// "host:port" -> parts. Returns false on a malformed string or port.
bool split_host_port(const std::string& s, std::string* host, std::uint16_t* port);

}  // namespace elp
