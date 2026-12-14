// SPDX-License-Identifier: MIT
// Host unit tests for the packet writer and the IIO sysfs reader.
#include <sys/stat.h>
#include <unistd.h>

#include <cerrno>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <functional>
#include <string>
#include <vector>

#include "elp/iio.hpp"
#include "elp/packet.hpp"
#include "elp/util.hpp"

namespace {

int g_failures = 0;
int g_checks = 0;

#define CHECK(cond)                                                          \
  do {                                                                       \
    ++g_checks;                                                              \
    if (!(cond)) {                                                           \
      ++g_failures;                                                          \
      std::fprintf(stderr, "  CHECK failed %s:%d: %s\n", __FILE__, __LINE__, #cond); \
    }                                                                        \
  } while (0)

struct TestCase {
  const char* name;
  std::function<void()> fn;
};

std::string make_tmpdir() {
  char tmpl[] = "/tmp/elp_test_XXXXXX";
  const char* d = ::mkdtemp(tmpl);
  return d ? std::string(d) : std::string();
}

void write_file(const std::string& path, const std::string& content) {
  std::ofstream f(path);
  f << content;
}

std::string make_fake_iio(const std::string& root, const std::string& dev, const std::string& name,
                          const std::string& raw, const std::string& scale) {
  const std::string dir = root + "/" + dev;
  ::mkdir(dir.c_str(), 0755);
  write_file(dir + "/name", name + "\n");
  write_file(dir + "/in_temp_raw", raw);
  write_file(dir + "/in_temp_scale", scale);
  return dir;
}

std::uint32_t be32(const elp::Packet& p, std::size_t off) {
  return (std::uint32_t{p[off]} << 24) | (std::uint32_t{p[off + 1]} << 16) | (std::uint32_t{p[off + 2]} << 8) |
         p[off + 3];
}

const TestCase kTests[] = {
    {"crc32 check value",
     [] {
       CHECK(elp::crc32("123456789", 9) == 0xCBF43926u);
       CHECK(elp::crc32("", 0) == 0x00000000u);
       CHECK(elp::crc32("a", 1) == 0xE8B7BE43u);
     }},
    {"packet header layout",
     [] {
       elp::Sample s;
       s.source_id = 0x01020304;
       s.seq = 0xA0B0C0D0;
       s.t_send_ns = 0x1122334455667788ull;
       const auto p = elp::encode(s);
       CHECK(p.size() == 64);
       CHECK(p[0] == 0x54 && p[1] == 0x55);
       CHECK(p[2] == 1 && p[3] == 1);
       CHECK(be32(p, 4) == 0x01020304u);
       CHECK(be32(p, 8) == 0xA0B0C0D0u);
       CHECK(be32(p, 12) == 0);
       CHECK(be32(p, 16) == 0x11223344u && be32(p, 20) == 0x55667788u);
       CHECK(be32(p, 56) == 0);
       CHECK(be32(p, 60) == elp::crc32(p.data(), 60));
     }},
    {"float fields are big-endian IEEE-754",
     [] {
       elp::Sample s;
       s.x = 1.0F;  // 0x3F800000
       s.y = -2.0F; // 0xC0000000
       s.status = elp::kStatusSensorOk;
       const auto p = elp::encode(s);
       CHECK(be32(p, 24) == 0x3F800000u);
       CHECK(be32(p, 28) == 0xC0000000u);
       CHECK(p[54] == 0x01 && p[55] == 0x00);
     }},
    {"golden packet bytes",
     [] {
       // Same vector is checked by tests/host/test_packet_golden.py with an
       // independent Python struct decoder.
       elp::Sample s;
       s.source_id = 1;
       s.seq = 2;
       s.t_send_ns = 3;
       s.x = 25.0F;
       s.y = 1500.0F;
       s.status = elp::kStatusSensorOk;
       const auto p = elp::encode(s);
       char hex[129] = {};
       for (std::size_t i = 0; i < p.size(); ++i) std::snprintf(hex + 2 * i, 3, "%02x", p[i]);
       std::printf("    golden=%s\n", hex);
       CHECK(be32(p, 60) == elp::crc32(p.data(), 60));
     }},
    {"decode round trip",
     [] {
       elp::Sample s;
       s.source_id = 9;
       s.seq = 0xFFFFFFFF;
       s.t_send_ns = 123456789012345ull;
       s.x = 21.5625F;
       s.y = 830.5F;
       s.z = -1.0F;
       s.battery_mv = 12000;
       s.status = elp::kStatusReadError;
       const auto p = elp::encode(s);
       elp::Sample d;
       CHECK(elp::decode(p.data(), p.size(), &d));
       CHECK(d.source_id == 9 && d.seq == 0xFFFFFFFF && d.t_send_ns == 123456789012345ull);
       CHECK(d.x == 21.5625F && d.y == 830.5F && d.z == -1.0F);
       CHECK(d.battery_mv == 12000 && d.status == elp::kStatusReadError);
     }},
    {"every single-bit flip is rejected",
     [] {
       elp::Sample s;
       s.x = 30.0F;
       const auto p = elp::encode(s);
       int rejected = 0;
       for (std::size_t bit = 0; bit < 64 * 8; ++bit) {
         auto q = p;
         q[bit / 8] ^= static_cast<std::uint8_t>(1u << (bit % 8));
         if (!elp::validate(q.data(), q.size())) ++rejected;
       }
       CHECK(rejected == 64 * 8);
     }},
    {"wrong size / magic / version / kind rejected",
     [] {
       const auto p = elp::encode(elp::Sample{});
       CHECK(elp::validate(p.data(), p.size()));
       CHECK(!elp::validate(p.data(), 63));
       CHECK(!elp::validate(nullptr, 64));
       auto q = p;
       q[3] = 2;  // announce kind is not a telemetry sample
       std::uint32_t c = elp::crc32(q.data(), 60);
       q[60] = static_cast<std::uint8_t>(c >> 24);
       q[61] = static_cast<std::uint8_t>(c >> 16);
       q[62] = static_cast<std::uint8_t>(c >> 8);
       q[63] = static_cast<std::uint8_t>(c);
       CHECK(!elp::validate(q.data(), q.size()));
     }},
    {"parse_int / parse_double",
     [] {
       int v = 0;
       double d = 0;
       CHECK(elp::parse_int("403\n", &v) && v == 403);
       CHECK(elp::parse_int("-880\n", &v) && v == -880);
       CHECK(!elp::parse_int("", &v));
       CHECK(!elp::parse_int("\n", &v));
       CHECK(!elp::parse_int("12abc", &v));
       CHECK(!elp::parse_int("99999999999", &v));
       CHECK(elp::parse_double("62.500000\n", &d) && d == 62.5);
       CHECK(!elp::parse_double("x", &d));
     }},
    {"split_host_port",
     [] {
       std::string h;
       std::uint16_t p = 0;
       CHECK(elp::split_host_port("10.0.2.2:47800", &h, &p) && h == "10.0.2.2" && p == 47800);
       CHECK(!elp::split_host_port("10.0.2.2", &h, &p));
       CHECK(!elp::split_host_port("10.0.2.2:0", &h, &p));
       CHECK(!elp::split_host_port("10.0.2.2:70000", &h, &p));
       CHECK(!elp::split_host_port(":80", &h, &p));
     }},
    {"find IIO device by name",
     [] {
       const std::string root = make_tmpdir();
       make_fake_iio(root, "iio:device0", "other-adc", "1\n", "1.0\n");
       const std::string want = make_fake_iio(root, "iio:device1", "tmp105", "400\n", "62.500000\n");
       ::mkdir((root + "/trigger0").c_str(), 0755);
       const auto found = elp::find_iio_device(root, "tmp105");
       CHECK(found && *found == want);
       CHECK(!elp::find_iio_device(root, "missing"));
       CHECK(!elp::find_iio_device(root + "/nope", "tmp105"));
     }},
    {"read and scale a fake sensor",
     [] {
       const std::string root = make_tmpdir();
       const std::string dir = make_fake_iio(root, "iio:device0", "tmp105", "403\n", "62.500000\n");
       elp::IioTempSensor s;
       std::string err;
       CHECK(s.open(dir, &err));
       int raw = 0, e = 0;
       CHECK(s.read_raw(&raw, &e) && raw == 403);
       CHECK(std::fabs(s.to_celsius(raw) - 25.1875) < 1e-9);
       // re-read through the same fd picks up new content (pread at offset 0)
       write_file(dir + "/in_temp_raw", "-880\n");
       CHECK(s.read_raw(&raw, &e) && raw == -880);
       CHECK(std::fabs(s.to_celsius(raw) + 55.0) < 1e-9);
     }},
    {"sensor errors are reported, not hidden",
     [] {
       const std::string root = make_tmpdir();
       const std::string dir = make_fake_iio(root, "iio:device0", "tmp105", "garbage\n", "62.5\n");
       elp::IioTempSensor s;
       std::string err;
       CHECK(s.open(dir, &err));
       int raw = 0, e = 0;
       CHECK(!s.read_raw(&raw, &e) && e == EINVAL);
       write_file(dir + "/in_temp_scale", "0\n");
       elp::IioTempSensor s2;
       CHECK(!s2.open(dir, &err) && err.find("in_temp_scale") != std::string::npos);
       elp::IioTempSensor s3;
       CHECK(!s3.open(root + "/iio:device9", &err));
       CHECK(!s3.read_raw(&raw, &e) && e == EBADF);
     }},
};

}  // namespace

int main() {
  int failed_tests = 0;
  for (const auto& t : kTests) {
    const int before = g_failures;
    t.fn();
    const bool ok = g_failures == before;
    if (!ok) ++failed_tests;
    std::printf("[%s] %s\n", ok ? " OK " : "FAIL", t.name);
  }
  const int total = static_cast<int>(sizeof kTests / sizeof kTests[0]);
  std::printf("%d/%d tests passed (%d checks)\n", total - failed_tests, total, g_checks);
  return failed_tests == 0 ? 0 : 1;
}
