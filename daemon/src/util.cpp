// SPDX-License-Identifier: MIT
#include "elp/util.hpp"

#include "elp/iio.hpp"

namespace elp {

bool split_host_port(const std::string& s, std::string* host, std::uint16_t* port) {
  const auto colon = s.rfind(':');
  if (colon == std::string::npos || colon == 0 || colon + 1 >= s.size()) return false;
  int p = 0;
  if (!parse_int(s.substr(colon + 1), &p) || p <= 0 || p > 65535) return false;
  *host = s.substr(0, colon);
  *port = static_cast<std::uint16_t>(p);
  return true;
}

}  // namespace elp
