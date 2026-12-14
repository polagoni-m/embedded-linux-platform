// SPDX-License-Identifier: MIT
//
// iio-latency: measure how long one userspace read of in_temp_raw takes.
//
//   iio-latency [--iio-name tmp105 | --iio-dir DIR] [--n 2000] [--warmup 50]
//               [--mode pread|open] [--csv FILE]
//
// --mode pread : fd kept open, one pread(fd, buf, 0) per sample (what telemetryd does)
// --mode open  : open + read + close per sample (what a shell 'cat' loop does)
// Every sample runs the driver's read_raw(), i.e. a full I2C transaction.
#include <fcntl.h>
#include <unistd.h>

#include <algorithm>
#include <cstdio>
#include <string>
#include <vector>

#include "elp/iio.hpp"
#include "elp/util.hpp"

namespace {
double pct(const std::vector<double>& v, double p) {
  // nearest-rank percentile on sorted data
  if (v.empty()) return 0.0;
  std::size_t k = static_cast<std::size_t>(p / 100.0 * static_cast<double>(v.size()) + 0.999999);
  if (k == 0) k = 1;
  if (k > v.size()) k = v.size();
  return v[k - 1];
}
}  // namespace

int main(int argc, char** argv) {
  std::string name = "tmp105", dir, mode = "pread", csv;
  std::string root = "/sys/bus/iio/devices";
  int n = 2000, warmup = 50;
  for (int i = 1; i < argc; ++i) {
    const std::string a = argv[i];
    const bool has = i + 1 < argc;
    if (a == "--iio-name" && has) name = argv[++i];
    else if (a == "--iio-dir" && has) dir = argv[++i];
    else if (a == "--sysfs-root" && has) root = argv[++i];
    else if (a == "--mode" && has) mode = argv[++i];
    else if (a == "--csv" && has) csv = argv[++i];
    else if (a == "--n" && has) { if (!elp::parse_int(argv[++i], &n) || n <= 0) return 2; }
    else if (a == "--warmup" && has) { if (!elp::parse_int(argv[++i], &warmup) || warmup < 0) return 2; }
    else {
      std::fprintf(stderr, "usage: iio-latency [--iio-name N | --iio-dir D] [--n N] [--warmup W] "
                           "[--mode pread|open] [--csv FILE]\n");
      return 2;
    }
  }
  if (mode != "pread" && mode != "open") return 2;
  if (dir.empty()) {
    const auto d = elp::find_iio_device(root, name);
    if (!d) {
      std::fprintf(stderr, "iio-latency: no IIO device named %s\n", name.c_str());
      return 1;
    }
    dir = *d;
  }
  const std::string raw_path = dir + "/in_temp_raw";
  elp::IioTempSensor sensor;
  std::string err;
  if (!sensor.open(dir, &err)) {
    std::fprintf(stderr, "iio-latency: %s\n", err.c_str());
    return 1;
  }
  std::vector<double> us;
  us.reserve(static_cast<std::size_t>(n));
  int errors = 0;
  long long sum_raw = 0;
  for (int i = 0; i < warmup + n; ++i) {
    int raw = 0, errnum = 0;
    bool ok = false;
    const std::uint64_t t0 = elp::mono_ns();
    if (mode == "pread") {
      ok = sensor.read_raw(&raw, &errnum);
    } else {
      const auto txt = elp::read_file(raw_path);
      ok = txt && elp::parse_int(*txt, &raw);
    }
    const std::uint64_t t1 = elp::mono_ns();
    if (i < warmup) continue;
    if (!ok) {
      ++errors;
      continue;
    }
    sum_raw += raw;
    us.push_back(static_cast<double>(t1 - t0) / 1000.0);
  }
  if (!csv.empty()) {
    if (FILE* f = std::fopen(csv.c_str(), "w")) {
      std::fprintf(f, "sample,us\n");
      for (std::size_t i = 0; i < us.size(); ++i) std::fprintf(f, "%zu,%.3f\n", i, us[i]);
      std::fclose(f);
    }
  }
  std::vector<double> s = us;
  std::sort(s.begin(), s.end());
  double mean = 0;
  for (double v : s) mean += v;
  if (!s.empty()) mean /= static_cast<double>(s.size());
  std::printf("mode=%s n=%zu errors=%d min_us=%.1f p50_us=%.1f p90_us=%.1f p99_us=%.1f max_us=%.1f mean_us=%.1f "
              "mean_temp_c=%.4f\n",
              mode.c_str(), s.size(), errors, s.empty() ? 0.0 : s.front(), pct(s, 50), pct(s, 90), pct(s, 99),
              s.empty() ? 0.0 : s.back(), mean,
              s.empty() ? 0.0 : static_cast<double>(sum_raw) / static_cast<double>(s.size()) * sensor.scale() / 1000.0);
  return errors == 0 ? 0 : 1;
}
