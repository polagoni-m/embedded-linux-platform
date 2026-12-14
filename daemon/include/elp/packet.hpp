// SPDX-License-Identifier: MIT
//
// 64-byte UDP telemetry packet writer.
//
// Wire format reimplemented from the author's robot-telemetry-net project
// (https://github.com/polagoni-m/robot-telemetry-net, include/rtn/telemetry.hpp)
// so that its receivers decode these packets unchanged. Only the writer side
// and the CRC are reimplemented here. Layout, big-endian:
//
//   off size field       notes
//   0   2    magic       0x5455 ("TU")
//   2   1    version     1
//   3   1    kind        1 = telemetry
//   4   4    source_id   sending node id
//   8   4    seq         per-stream sequence number (wraps at 2^32)
//   12  4    reserved    0
//   16  8    t_send_ns   sender CLOCK_MONOTONIC in ns
//   24  16   x, y, z, yaw         f32
//   40  12   vx, vy, wz           f32
//   52  2    battery_mv
//   54  2    status      bit flags
//   56  4    reserved    0
//   60  4    crc32       CRC-32 (IEEE) over bytes [0,60)
//
// Sensor mapping used by telemetryd (documented in daemon/README.md):
//   x  = temperature in degC
//   y  = duration of the sysfs read that produced the sample, in microseconds
//   status bit 8 = sensor sample valid, bit 9 = last read failed,
//   bit 10 = no sensor present (heartbeat only).
#pragma once

#include <array>
#include <cstddef>
#include <cstdint>

namespace elp {

constexpr std::uint16_t kMagic = 0x5455;
constexpr std::uint8_t kVersion = 1;
constexpr std::uint8_t kKindTelemetry = 1;
constexpr std::size_t kPacketSize = 64;
constexpr std::size_t kCrcOffset = 60;

constexpr std::uint16_t kStatusSensorOk = 1u << 8;
constexpr std::uint16_t kStatusReadError = 1u << 9;
constexpr std::uint16_t kStatusNoSensor = 1u << 10;

struct Sample {
  std::uint32_t source_id = 0;
  std::uint32_t seq = 0;
  std::uint64_t t_send_ns = 0;
  float x = 0, y = 0, z = 0, yaw = 0;
  float vx = 0, vy = 0, wz = 0;
  std::uint16_t battery_mv = 0;
  std::uint16_t status = 0;
};

using Packet = std::array<std::uint8_t, kPacketSize>;

/// CRC-32 (IEEE 802.3, reflected polynomial 0xEDB88320). crc32("123456789") == 0xCBF43926.
std::uint32_t crc32(const void* data, std::size_t len);

/// Serialise one sample into a 64-byte datagram (CRC filled in).
Packet encode(const Sample& s);

/// True if size, magic, version, kind and CRC are all valid.
bool validate(const std::uint8_t* data, std::size_t n);

/// Decode a validated packet (used by telemetry-probe and the tests).
bool decode(const std::uint8_t* data, std::size_t n, Sample* out);

}  // namespace elp
