# Why the sensor driver runs on vexpress-a9 and not on aarch64 virt

The driver needs a real I2C controller with a TMP105 behind it. QEMU's
`virt` machine has no I2C bus, so a `tmp105` device cannot be attached to it:

```
$ qemu-system-aarch64 -M virt -cpu cortex-a53 -nographic -nic none -device tmp105,address=0x48
qemu-system-aarch64: -device tmp105,address=0x48: No 'i2c-bus' bus found for device 'tmp105'
```

(QEMU 8.2.2, Ubuntu 24.04; recorded in `results/vexpress/virt_has_no_i2c.txt`.) There is no `-device` I2C host controller that
plugs into `virt` either, so option (a) from the plan does not work.

Options considered:

| Option | Real QEMU device models? | Effort | Chosen |
|---|---|---|---|
| (a) `virt` + `-device` I2C controller + `tmp105` | n/a, no such controller for virt | - | no |
| (b) machine with an I2C controller, `tmp105` on its bus | yes (SBCon I2C + TMP105) | Buildroot config for a second arch | **yes** |
| (c) platform driver for a custom MMIO sensor model | needs a QEMU patch | QEMU fork | no |

## What is used

* Machine: `qemu-system-arm -M vexpress-a9` (Cortex-A9, 32-bit), see
  `scripts/run_vexpress.sh`.
* Bus: the motherboard's "DVI" SBCon I2C controller at `0x10016000`
  (Linux driver `i2c-versatile`, bit-banged through `i2c-algo-bit`). In the
  kernel's `vexpress-v2m.dtsi` the node has the label `v2m_i2c_dvi`.
* Sensor: QEMU's `tmp105` model, added with
  `-device tmp105,id=tmp0,address=0x48`. QEMU attaches it to the first I2C
  bus it finds, which is that controller.
* The temperature is changed from the host at run time through QMP:
  `qom-set /machine/peripheral/tmp0 temperature <milli-degC>`. The tests use
  this to check the driver against known values.
* Device tree: the board DTB is the in-tree `vexpress-v2p-ca9.dtb` plus the
  overlay `br2-external/board/elp/qemu-vexpress/elp-tmp105-overlay.dts`,
  merged with `fdtoverlay` in the post-image script:

```dts
&v2m_i2c_dvi {
	#address-cells = <1>;
	#size-cells = <0>;

	temperature-sensor@48 {
		compatible = "ti,tmp105";
		reg = <0x48>;
		label = "board-temp";
	};
};
```

## Consequences

* There are two Buildroot configurations:
  * `elp_qemu_vexpress_defconfig` (ARMv7) is the sensor, driver and telemetry
    target;
  * `elp_qemu_aarch64_defconfig` is the U-Boot verified-boot and A/B OTA
    target.
* The same driver and daemon packages are built for both. On aarch64
  `telemetryd` runs with `--no-sensor-ok` and sends heartbeat packets with
  status `NO_SENSOR`, because that machine has no sensor. The health check
  uses those packets.
* The in-tree `lm75` hwmon driver also matches `ti,tmp105`. The kernel
  fragment disables it, so the out-of-tree IIO driver is the only one that
  can bind.
