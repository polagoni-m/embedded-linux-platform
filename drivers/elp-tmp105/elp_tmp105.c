// SPDX-License-Identifier: GPL-2.0-only
/*
 * IIO driver for the TI TMP105 digital temperature sensor (I2C).
 *
 * Out-of-tree driver written for the embedded-linux-platform project. It is
 * exercised against QEMU's tmp105 device model on the vexpress-a9 machine.
 *
 * Register map (TMP105 datasheet, SBOS363):
 *   0x00 temperature  16 bit, big-endian, left-justified two's complement,
 *                     12 significant bits, 0.0625 degC per LSB
 *   0x01 config       8 bit: SD(0) TM(1) POL(2) F1:F0(4:3) R1:R0(6:5) OS(7)
 *   0x02 T_low        16 bit, same format as temperature
 *   0x03 T_high       16 bit, same format as temperature
 *
 * The driver exposes one IIO channel:
 *   in_temp_raw                 signed, 1/16 degC per count
 *   in_temp_scale               62.5 (milli degC per count, IIO convention)
 *   in_temp_resolution_bits     9..12, selects the conversion resolution
 *   in_temp_resolution_bits_available
 */

#include <linux/bitfield.h>
#include <linux/bits.h>
#include <linux/delay.h>
#include <linux/err.h>
#include <linux/i2c.h>
#include <linux/iio/iio.h>
#include <linux/kernel.h>
#include <linux/kstrtox.h>
#include <linux/mod_devicetable.h>
#include <linux/module.h>
#include <linux/mutex.h>
#include <linux/pm.h>
#include <linux/regulator/consumer.h>
#include <linux/sysfs.h>

#define TMP105_REG_TEMP		0x00
#define TMP105_REG_CONF		0x01
#define TMP105_REG_TLOW		0x02
#define TMP105_REG_THIGH	0x03

#define TMP105_CONF_SD		BIT(0)	/* shutdown */
#define TMP105_CONF_TM		BIT(1)	/* thermostat mode: 1 = interrupt */
#define TMP105_CONF_POL		BIT(2)	/* ALERT polarity */
#define TMP105_CONF_FQ		GENMASK(4, 3)	/* fault queue */
#define TMP105_CONF_RES		GENMASK(6, 5)	/* resolution: 0 = 9 bit .. 3 = 12 bit */
#define TMP105_CONF_OS		BIT(7)	/* one-shot */

#define TMP105_RES_MIN_BITS	9
#define TMP105_RES_MAX_BITS	12

/* Typical conversion time per resolution, 9..12 bit (datasheet, in us). */
static const unsigned int tmp105_conv_time_us[] = { 27500, 55000, 110000, 220000 };

struct tmp105_data {
	struct i2c_client *client;
	/*
	 * Serialises access to the device: the config register is updated
	 * with read-modify-write, and a temperature read must not race with a
	 * resolution change.
	 */
	struct mutex lock;
	u8 config;		/* cached copy of the config register */
};

static int tmp105_write_config(struct tmp105_data *data, u8 config)
{
	struct i2c_client *client = data->client;
	int ret;

	ret = i2c_smbus_write_byte_data(client, TMP105_REG_CONF, config);
	if (ret < 0)
		return ret;

	/* Read back: catches a missing or non-TMP105 device at this address. */
	ret = i2c_smbus_read_byte_data(client, TMP105_REG_CONF);
	if (ret < 0)
		return ret;
	if ((ret & ~TMP105_CONF_OS) != (config & ~TMP105_CONF_OS)) {
		dev_err(&client->dev, "config readback mismatch: wrote 0x%02x, read 0x%02x\n",
			config, ret);
		return -EIO;
	}

	data->config = config;
	return 0;
}

static unsigned int tmp105_res_bits(u8 config)
{
	return TMP105_RES_MIN_BITS + FIELD_GET(TMP105_CONF_RES, config);
}

static int tmp105_read_temp(struct tmp105_data *data, int *val)
{
	int ret;

	mutex_lock(&data->lock);
	ret = i2c_smbus_read_word_swapped(data->client, TMP105_REG_TEMP);
	mutex_unlock(&data->lock);
	if (ret < 0) {
		dev_err_ratelimited(&data->client->dev, "temperature read failed: %d\n", ret);
		return ret;
	}

	/* 16-bit left-justified two's complement -> 12-bit signed count. */
	*val = sign_extend32(ret, 15) >> 4;
	return 0;
}

static int tmp105_read_raw(struct iio_dev *indio_dev, struct iio_chan_spec const *chan,
			   int *val, int *val2, long mask)
{
	struct tmp105_data *data = iio_priv(indio_dev);
	int ret;

	switch (mask) {
	case IIO_CHAN_INFO_RAW:
		ret = tmp105_read_temp(data, val);
		if (ret)
			return ret;
		return IIO_VAL_INT;
	case IIO_CHAN_INFO_SCALE:
		/* 0.0625 degC = 62.5 milli degC per count */
		*val = 62;
		*val2 = 500000;
		return IIO_VAL_INT_PLUS_MICRO;
	default:
		return -EINVAL;
	}
}

static ssize_t tmp105_resolution_show(struct iio_dev *indio_dev, uintptr_t private,
				      const struct iio_chan_spec *chan, char *buf)
{
	struct tmp105_data *data = iio_priv(indio_dev);
	unsigned int bits;

	mutex_lock(&data->lock);
	bits = tmp105_res_bits(data->config);
	mutex_unlock(&data->lock);

	return sysfs_emit(buf, "%u\n", bits);
}

static ssize_t tmp105_resolution_store(struct iio_dev *indio_dev, uintptr_t private,
				       const struct iio_chan_spec *chan, const char *buf,
				       size_t len)
{
	struct tmp105_data *data = iio_priv(indio_dev);
	unsigned int bits;
	u8 config;
	int ret;

	ret = kstrtouint(buf, 10, &bits);
	if (ret)
		return ret;
	if (bits < TMP105_RES_MIN_BITS || bits > TMP105_RES_MAX_BITS)
		return -EINVAL;

	mutex_lock(&data->lock);
	config = data->config & ~TMP105_CONF_RES;
	config |= FIELD_PREP(TMP105_CONF_RES, bits - TMP105_RES_MIN_BITS);
	ret = tmp105_write_config(data, config);
	mutex_unlock(&data->lock);
	if (ret)
		return ret;

	/* The next sample at the new resolution is ready after one conversion. */
	fsleep(tmp105_conv_time_us[bits - TMP105_RES_MIN_BITS]);
	return len;
}

static ssize_t tmp105_resolution_avail(struct iio_dev *indio_dev, uintptr_t private,
				       const struct iio_chan_spec *chan, char *buf)
{
	return sysfs_emit(buf, "9 10 11 12\n");
}

static const struct iio_chan_spec_ext_info tmp105_ext_info[] = {
	{
		.name = "resolution_bits",
		.shared = IIO_SEPARATE,
		.read = tmp105_resolution_show,
		.write = tmp105_resolution_store,
	},
	{
		.name = "resolution_bits_available",
		.shared = IIO_SEPARATE,
		.read = tmp105_resolution_avail,
	},
	{ }
};

static const struct iio_chan_spec tmp105_channels[] = {
	{
		.type = IIO_TEMP,
		.info_mask_separate = BIT(IIO_CHAN_INFO_RAW) | BIT(IIO_CHAN_INFO_SCALE),
		.ext_info = tmp105_ext_info,
	},
};

static const struct iio_info tmp105_info = {
	.read_raw = tmp105_read_raw,
};

static int tmp105_set_shutdown(struct tmp105_data *data, bool shutdown)
{
	u8 config;
	int ret;

	mutex_lock(&data->lock);
	config = data->config;
	if (shutdown)
		config |= TMP105_CONF_SD;
	else
		config &= ~TMP105_CONF_SD;
	ret = tmp105_write_config(data, config);
	mutex_unlock(&data->lock);
	return ret;
}

/* devm action: leave the sensor in low-power shutdown when the driver goes away. */
static void tmp105_power_down(void *arg)
{
	struct tmp105_data *data = arg;
	int ret;

	ret = tmp105_set_shutdown(data, true);
	if (ret)
		dev_warn(&data->client->dev, "failed to enter shutdown: %d\n", ret);
	else
		dev_info(&data->client->dev, "removed, sensor in shutdown mode\n");
}

static int tmp105_probe(struct i2c_client *client)
{
	struct device *dev = &client->dev;
	struct iio_dev *indio_dev;
	struct tmp105_data *data;
	u8 config;
	int ret;

	if (!i2c_check_functionality(client->adapter,
				     I2C_FUNC_SMBUS_BYTE_DATA | I2C_FUNC_SMBUS_WORD_DATA))
		return dev_err_probe(dev, -EOPNOTSUPP,
				     "adapter lacks SMBus byte/word data support\n");

	ret = devm_regulator_get_enable(dev, "vs");
	if (ret)
		return dev_err_probe(dev, ret, "failed to enable vs supply\n");

	indio_dev = devm_iio_device_alloc(dev, sizeof(*data));
	if (!indio_dev)
		return -ENOMEM;

	data = iio_priv(indio_dev);
	data->client = client;
	ret = devm_mutex_init(dev, &data->lock);
	if (ret)
		return ret;

	/* Presence check before touching anything. */
	ret = i2c_smbus_read_byte_data(client, TMP105_REG_CONF);
	if (ret < 0)
		return dev_err_probe(dev, -ENODEV, "no response at 0x%02x (%d)\n",
				     client->addr, ret);

	/* Continuous conversion, comparator mode, 12-bit resolution. */
	config = FIELD_PREP(TMP105_CONF_RES, TMP105_RES_MAX_BITS - TMP105_RES_MIN_BITS);
	mutex_lock(&data->lock);
	ret = tmp105_write_config(data, config);
	mutex_unlock(&data->lock);
	if (ret)
		return dev_err_probe(dev, ret, "failed to configure sensor\n");

	ret = devm_add_action_or_reset(dev, tmp105_power_down, data);
	if (ret)
		return ret;

	indio_dev->name = "tmp105";
	indio_dev->info = &tmp105_info;
	indio_dev->modes = INDIO_DIRECT_MODE;
	indio_dev->channels = tmp105_channels;
	indio_dev->num_channels = ARRAY_SIZE(tmp105_channels);

	ret = devm_iio_device_register(dev, indio_dev);
	if (ret)
		return dev_err_probe(dev, ret, "failed to register IIO device\n");

	i2c_set_clientdata(client, indio_dev);
	dev_info(dev, "TMP105 at 0x%02x registered as %s, %u-bit\n", client->addr,
		 dev_name(&indio_dev->dev), tmp105_res_bits(data->config));
	return 0;
}

static int tmp105_suspend(struct device *dev)
{
	struct iio_dev *indio_dev = i2c_get_clientdata(to_i2c_client(dev));

	return tmp105_set_shutdown(iio_priv(indio_dev), true);
}

static int tmp105_resume(struct device *dev)
{
	struct iio_dev *indio_dev = i2c_get_clientdata(to_i2c_client(dev));
	struct tmp105_data *data = iio_priv(indio_dev);
	int ret;

	ret = tmp105_set_shutdown(data, false);
	if (ret)
		return ret;
	fsleep(tmp105_conv_time_us[tmp105_res_bits(data->config) - TMP105_RES_MIN_BITS]);
	return 0;
}

static DEFINE_SIMPLE_DEV_PM_OPS(tmp105_pm_ops, tmp105_suspend, tmp105_resume);

static const struct of_device_id tmp105_of_match[] = {
	{ .compatible = "ti,tmp105" },
	{ }
};
MODULE_DEVICE_TABLE(of, tmp105_of_match);

static const struct i2c_device_id tmp105_id[] = {
	{ "tmp105" },
	{ }
};
MODULE_DEVICE_TABLE(i2c, tmp105_id);

static struct i2c_driver tmp105_driver = {
	.driver = {
		.name = "elp_tmp105",
		.of_match_table = tmp105_of_match,
		.pm = pm_sleep_ptr(&tmp105_pm_ops),
	},
	.probe = tmp105_probe,
	.id_table = tmp105_id,
};
module_i2c_driver(tmp105_driver);

MODULE_AUTHOR("Mayank Goud Polagoni");
MODULE_DESCRIPTION("TI TMP105 temperature sensor IIO driver");
MODULE_LICENSE("GPL");
