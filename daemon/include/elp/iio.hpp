// SPDX-License-Identifier: MIT
//
// Minimal reader for an IIO temperature channel through sysfs:
//   <dev>/name            device name, e.g. "tmp105"
//   <dev>/in_temp_raw     signed integer count
//   <dev>/in_temp_scale   milli degC per count (IIO convention)
//
// in_temp_raw is kept open and re-read with pread(fd, ..., 0): every pread at
// offset 0 runs the driver's read_raw() again, so the daemon pays one
// syscall per sample instead of open/read/close.
#pragma once

#include <optional>
#include <string>

namespace elp {

/// Parse a sysfs integer ("-403\n"). Rejects empty strings and trailing junk.
bool parse_int(const std::string& s, int* out);
/// Parse a sysfs decimal ("62.500000\n").
bool parse_double(const std::string& s, double* out);

/// Return the directory of the first IIO device under `root` whose name matches.
std::optional<std::string> find_iio_device(const std::string& root, const std::string& name);

class IioTempSensor {
 public:
  IioTempSensor() = default;
  ~IioTempSensor();
  IioTempSensor(const IioTempSensor&) = delete;
  IioTempSensor& operator=(const IioTempSensor&) = delete;

  /// Open <dir>/in_temp_raw and read <dir>/in_temp_scale. On failure returns
  /// false and fills *err with a message.
  bool open(const std::string& dir, std::string* err);
  void close();
  bool is_open() const { return fd_ >= 0; }

  /// One sample. On failure returns false and sets *errnum (errno value, or
  /// EINVAL if the text could not be parsed).
  bool read_raw(int* raw, int* errnum);

  /// milli degC per count
  double scale() const { return scale_; }
  /// raw * scale / 1000
  double to_celsius(int raw) const { return raw * scale_ / 1000.0; }
  const std::string& dir() const { return dir_; }

 private:
  int fd_ = -1;
  double scale_ = 1.0;
  std::string dir_;
};

/// Read a whole (small) sysfs file. Returns std::nullopt on error.
std::optional<std::string> read_file(const std::string& path);

}  // namespace elp
