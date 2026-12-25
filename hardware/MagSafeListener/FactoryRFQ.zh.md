# 询价 — Takt MagSafe Listener EVT-0

请为 Takt MagSafe Listener 的五台 EVT-0 工作样机报价。

本询价面向已能量产 MagSafe 与 USB-C 配件的工厂。请确认能否完成麦克风阵列和
USB Audio Class 2.0 身份，或指出负责音频的合作方。

这是已锁定的桌面圆盘设计，不是开放式外观需求。请按
[`PrototypeDesign.md`](PrototypeDesign.md)、[`drawings/`](drawings/) 图纸，以及
[`cad/Takt-MagSafe-Listener-EVT-0.step`](cad/Takt-MagSafe-Listener-EVT-0.step) 三维模型制作。
如果无法满足锁定尺寸，请先确认，不要改成其他外形、蓝牙连接，或通用 USB
麦克风名称。

## 制作要求

- 哑光桌面圆盘，外径 92.0 mm，高度 24.0 mm，颜色见 Finishes.md
- Ø 56.0 mm 磁吸垫下方放置 MagSafe 磁环
- 侧壁四颗远场 MEMS 麦克风
- 橘黄色录音灯环，仅在 USB 音频串流时点亮
- 内置带保护电路的电池，容量 800–1200 mAh
- USB-C 插座，每台配一条 300 mm USB-C 线
- USB Audio Class 2.0，48 kHz 单声道
- USB 产品字符串必须精确为 `Takt MagSafe Listener`
- USB 厂商字符串必须精确为 `Takt`

## 请回复

1. 五台 EVT-0 的单价，以及模具或 NRE 费用
2. 交货周期
3. 建议的编解码芯片、MCU、MEMS 型号和电芯，供审核
4. 确认 USB 产品字符串可以锁定为 `Takt MagSafe Listener`
5. 任何无法保证的尺寸

## 验收

样机必须通过 [`AcceptanceTests.md`](AcceptanceTests.md) 才可接受。
样机到达后，Takt 会在真机 iPhone 上复测。

## 包装

按采购订单地址发货。外箱标注 `Takt MagSafe Listener EVT-0`。
