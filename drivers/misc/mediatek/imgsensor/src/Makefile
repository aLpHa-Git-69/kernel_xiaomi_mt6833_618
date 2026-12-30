LINUXINCLUDE := $(DEVCIE_MODULES_INCLUDE) $(LINUXINCLUDE)
# SPDX-License-Identifier: GPL-2.0
# Copyright (C) 2020 MediaTek Inc.


subdir-ccflags-y += \
	-I$(DEVICE_MODULES_PATH)/drivers/misc/mediatek/include/ \
	-I$(DEVICE_MODULES_PATH)/drivers/i2c/busses/ \
	-I$(DEVICE_MODULES_PATH)/drivers/misc/mediatek/ccu/inc \
	-I$(DEVICE_MODULES_PATH)/drivers/misc/mediatek/imgsensor/inc \
	-I$(DEVICE_MODULES_PATH)/drivers/misc/mediatek/cam_cal/inc \
	-DDEBUG \

ifeq ($(CONFIG_MACH_CAMERA_MT6833),y)
MTK_PLATFORM := mt6853
subdir-ccflags-y += -I$(DEVICE_MODULES_PATH)/drivers/misc/mediatek/smi \
	-I$(DEVICE_MODULES_PATH)/drivers/misc/mediatek/include/mt-plat/ \
	-I$(DEVICE_MODULES_PATH)/drivers/misc/mediatek/imgsensor/src/$(MTK_PLATFORM) \
	-I$(DEVICE_MODULES_PATH)/drivers/misc/mediatek/imgsensor/src/CamelliaImgsensor
endif

obj-$(CONFIG_MTK_IMGSENSOR_ISP3_Z) += isp3_z/
obj-$(CONFIG_MTK_IMGSENSOR_ISP3_M) += isp3_m/
obj-$(CONFIG_MTK_IMGSENSOR_ISP4_T) += isp4_t/
obj-$(CONFIG_MTK_IMGSENSOR_ISP4_C) += isp4_c/
obj-$(CONFIG_MTK_IMGSENSOR) += isp6s/
ifeq ($(CONFIG_MACH_CAMERA_MT6833),y)
obj-$(CONFIG_MTK_IMGSENSOR_ISP6S_MON) += mt6853/
else
obj-$(CONFIG_MTK_IMGSENSOR_ISP6S_MON) += isp6s_mon/
endif
obj-$(CONFIG_MTK_IMGSENSOR_ISP6S_MOU) += isp6s_mou/
obj-$(CONFIG_MTK_IMGSENSOR_ISP6S_LAG) += isp6s_lag/

$(info imgsensor CONFIG_MTK_IMGSENSOR_ISP3_Z = $(CONFIG_MTK_IMGSENSOR_ISP3_Z))
$(info imgsensor CONFIG_MTK_IMGSENSOR_ISP3_M = $(CONFIG_MTK_IMGSENSOR_ISP3_M))
$(info imgsensor CONFIG_MTK_IMGSENSOR_ISP4_T = $(CONFIG_MTK_IMGSENSOR_ISP4_T))
$(info imgsensor CONFIG_MTK_IMGSENSOR_ISP4_C = $(CONFIG_MTK_IMGSENSOR_ISP4_C))
$(info imgsensor CONFIG_MTK_IMGSENSOR = $(CONFIG_MTK_IMGSENSOR))
$(info imgsensor CONFIG_MTK_IMGSENSOR_ISP6S_MON = $(CONFIG_MTK_IMGSENSOR_ISP6S_MON))
$(info imgsensor CONFIG_MTK_IMGSENSOR_ISP6S_MOU = $(CONFIG_MTK_IMGSENSOR_ISP6S_MOU))
$(info imgsensor CONFIG_MTK_IMGSENSOR_ISP6S_LAG = $(CONFIG_MTK_IMGSENSOR_ISP6S_LAG))
