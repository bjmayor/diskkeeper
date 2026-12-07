# 0004 首发走 Setapp，界面多语言

日期：2026-12-07 · 状态：已采纳（用户决定）。部分取代 ADR 0002（直销仍可作为以后的第二渠道）。

## 背景
评估"现在有没有人会付费"：卖点（增长预测 / 自动保持）还没做完、只在一台机器上测过、没有支付 / 授权 / 官网 / 获客渠道。用户决定开发完后放到 Setapp。

## 决定
- 首发渠道 Setapp（会员制）。Setapp 版要求（docs.setapp.com，2026-12 查）：
  - 单独的 bundle ID：`dev.d60lab.diskkeeper-setapp`（以 `-setapp` 结尾，注册后不能改）。
  - Developer ID 签名 + **公证**；上传 zip 里只有一个根目录放 .app，不能有 `__MACOSX`。
  - 集成 Setapp Framework（或 Vendor API）；**不能有**自己的授权、内购、Sparkle、广告 SDK。MacPaw 的 setapp-framework-skills 有提交前检查。
  - 不要求沙盒（我们不开沙盒，见 ADR 0002）。
- 收入：会员收入的 70% 按"用户当期打开过哪些 App"分给开发者（按价格档加权）；试用期使用不计。
- 界面多语言：Setapp 用户主要在欧美。首批 10 种：en、zh-Hans、zh-Hant、ja、ko、de、fr、es、pt-BR、it。

## 影响
- 不再需要自己做支付 / 授权 / Sparkle / 官网购买页（直销以后再说）。
- 收入取决于"被打开"：菜单栏常驻 + 低空间提醒 + 增长预测对 Setapp 模式也最有利。
- 翻译先由 Claude 生成，上架前需要母语者抽查（尤其 de / ja）。
