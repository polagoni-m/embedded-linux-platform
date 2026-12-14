// SPDX-License-Identifier: MIT
#include "elp/packet.hpp"

#include <cstring>

namespace elp {
namespace {

std::array<std::uint32_t, 256> make_table() {
  std::array<std::uint32_t, 256> t{};
  for (std::uint32_t i = 0; i < 256; ++i) {
    std::uint32_t c = i;
    for (int k = 0; k < 8; ++k) c = (c & 1u) ? (0xEDB88320u ^ (c >> 1)) : (c >> 1);
    t[i] = c;
  }
  return t;
}

const std::array<std::uint32_t, 256> kTable = make_table();

void put_u16(std::uint8_t* p, std::uint16_t v) {
  p[0] = static_cast<std::uint8_t>(v >> 8);
  p[1] = static_cast<std::uint8_t>(v);
}
void put_u32(std::uint8_t* p, std::uint32_t v) {
  p[0] = static_cast<std::uint8_t>(v >> 24);
  p[1] = static_cast<std::uint8_t>(v >> 16);
  p[2] = static_cast<std::uint8_t>(v >> 8);
  p[3] = static_cast<std::uint8_t>(v);
}
void put_u64(std::uint8_t* p, std::uint64_t v) {
  put_u32(p, static_cast<std::uint32_t>(v >> 32));
  put_u32(p + 4, static_cast<std::uint32_t>(v));
}
void put_f32(std::uint8_t* p, float f) {
  std::uint32_t bits = 0;
  static_assert(sizeof bits == sizeof f, "IEEE-754 binary32 expected");
  std::memcpy(&bits, &f, sizeof bits);
  put_u32(p, bits);
}
std::uint16_t get_u16(const std::uint8_t* p) {
  return static_cast<std::uint16_t>((p[0] << 8) | p[1]);
}
std::uint32_t get_u32(const std::uint8_t* p) {
  return (std::uint32_t{p[0]} << 24) | (std::uint32_t{p[1]} << 16) | (std::uint32_t{p[2]} << 8) |
         std::uint32_t{p[3]};
}
std::uint64_t get_u64(const std::uint8_t* p) {
  return (std::uint64_t{get_u32(p)} << 32) | get_u32(p + 4);
}
float get_f32(const std::uint8_t* p) {
  const std::uint32_t bits = get_u32(p);
  float f = 0.0F;
  std::memcpy(&f, &bits, sizeof f);
  return f;
}

}  // namespace

std::uint32_t crc32(const void* data, std::size_t len) {
  const auto* b = static_cast<const std::uint8_t*>(data);
  std::uint32_t c = 0xFFFFFFFFu;
  for (std::size_t i = 0; i < len; ++i) c = kTable[(c ^ b[i]) & 0xFFu] ^ (c >> 8);
  return c ^ 0xFFFFFFFFu;
}

Packet encode(const Sample& s) {
  Packet p{};
  put_u16(&p[0], kMagic);
  p[2] = kVersion;
  p[3] = kKindTelemetry;
  put_u32(&p[4], s.source_id);
  put_u32(&p[8], s.seq);
  put_u32(&p[12], 0);
  put_u64(&p[16], s.t_send_ns);
  put_f32(&p[24], s.x);
  put_f32(&p[28], s.y);
  put_f32(&p[32], s.z);
  put_f32(&p[36], s.yaw);
  put_f32(&p[40], s.vx);
  put_f32(&p[44], s.vy);
  put_f32(&p[48], s.wz);
  put_u16(&p[52], s.battery_mv);
  put_u16(&p[54], s.status);
  put_u32(&p[56], 0);
  put_u32(&p[kCrcOffset], crc32(p.data(), kCrcOffset));
  return p;
}

bool validate(const std::uint8_t* d, std::size_t n) {
  if (d == nullptr || n != kPacketSize) return false;
  if (get_u16(d) != kMagic || d[2] != kVersion || d[3] != kKindTelemetry) return false;
  return get_u32(d + kCrcOffset) == crc32(d, kCrcOffset);
}

bool decode(const std::uint8_t* d, std::size_t n, Sample* out) {
  if (!validate(d, n) || out == nullptr) return false;
  Sample s;
  s.source_id = get_u32(d + 4);
  s.seq = get_u32(d + 8);
  s.t_send_ns = get_u64(d + 16);
  s.x = get_f32(d + 24);
  s.y = get_f32(d + 28);
  s.z = get_f32(d + 32);
  s.yaw = get_f32(d + 36);
  s.vx = get_f32(d + 40);
  s.vy = get_f32(d + 44);
  s.wz = get_f32(d + 48);
  s.battery_mv = get_u16(d + 52);
  s.status = get_u16(d + 54);
  *out = s;
  return true;
}

}  // namespace elp
