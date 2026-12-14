// SPDX-License-Identifier: MIT
#include "elp/iio.hpp"

#include <dirent.h>
#include <fcntl.h>
#include <unistd.h>

#include <algorithm>
#include <cerrno>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <vector>

namespace elp {
namespace {

std::string trim(const std::string& s) {
  const auto b = s.find_first_not_of(" \t\r\n");
  if (b == std::string::npos) return {};
  const auto e = s.find_last_not_of(" \t\r\n");
  return s.substr(b, e - b + 1);
}

}  // namespace

bool parse_int(const std::string& s, int* out) {
  const std::string t = trim(s);
  if (t.empty()) return false;
  errno = 0;
  char* end = nullptr;
  const long v = std::strtol(t.c_str(), &end, 10);
  if (errno != 0 || end == t.c_str() || *end != '\0' || v < INT32_MIN || v > INT32_MAX) return false;
  *out = static_cast<int>(v);
  return true;
}

bool parse_double(const std::string& s, double* out) {
  const std::string t = trim(s);
  if (t.empty()) return false;
  errno = 0;
  char* end = nullptr;
  const double v = std::strtod(t.c_str(), &end);
  if (errno != 0 || end == t.c_str() || *end != '\0') return false;
  *out = v;
  return true;
}

std::optional<std::string> read_file(const std::string& path) {
  const int fd = ::open(path.c_str(), O_RDONLY | O_CLOEXEC);
  if (fd < 0) return std::nullopt;
  char buf[256];
  const ssize_t n = ::read(fd, buf, sizeof buf - 1);
  const int saved = errno;
  ::close(fd);
  if (n < 0) {
    errno = saved;
    return std::nullopt;
  }
  return std::string(buf, static_cast<std::size_t>(n));
}

std::optional<std::string> find_iio_device(const std::string& root, const std::string& name) {
  DIR* d = ::opendir(root.c_str());
  if (d == nullptr) return std::nullopt;
  std::vector<std::string> entries;
  while (const dirent* e = ::readdir(d)) {
    if (std::strncmp(e->d_name, "iio:device", 10) == 0) entries.emplace_back(e->d_name);
  }
  ::closedir(d);
  std::sort(entries.begin(), entries.end());  // deterministic: lowest index first
  for (const auto& e : entries) {
    const std::string dir = root + "/" + e;
    const auto n = read_file(dir + "/name");
    if (n && trim(*n) == name) return dir;
  }
  return std::nullopt;
}

IioTempSensor::~IioTempSensor() { close(); }

void IioTempSensor::close() {
  if (fd_ >= 0) ::close(fd_);
  fd_ = -1;
}

bool IioTempSensor::open(const std::string& dir, std::string* err) {
  close();
  const auto scale_txt = read_file(dir + "/in_temp_scale");
  double scale = 0.0;
  if (!scale_txt) {
    if (err) *err = dir + "/in_temp_scale: " + std::strerror(errno);
    return false;
  }
  if (!parse_double(*scale_txt, &scale) || scale <= 0.0) {
    if (err) *err = dir + "/in_temp_scale: unparsable '" + trim(*scale_txt) + "'";
    return false;
  }
  const std::string raw = dir + "/in_temp_raw";
  const int fd = ::open(raw.c_str(), O_RDONLY | O_CLOEXEC);
  if (fd < 0) {
    if (err) *err = raw + ": " + std::strerror(errno);
    return false;
  }
  fd_ = fd;
  scale_ = scale;
  dir_ = dir;
  return true;
}

bool IioTempSensor::read_raw(int* raw, int* errnum) {
  if (fd_ < 0) {
    if (errnum) *errnum = EBADF;
    return false;
  }
  char buf[32];
  const ssize_t n = ::pread(fd_, buf, sizeof buf - 1, 0);
  if (n < 0) {
    if (errnum) *errnum = errno;
    return false;
  }
  if (!parse_int(std::string(buf, static_cast<std::size_t>(n)), raw)) {
    if (errnum) *errnum = EINVAL;
    return false;
  }
  return true;
}

}  // namespace elp
