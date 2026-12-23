# SignPulse

轻量、原生的 macOS 菜单栏常驻控制台，专为**免费个人 Apple ID（Personal Team）**自签的 iOS App 提供可视化有效期监控、自动无线续签与真机实用运维能力。

## 核心能力

- **菜单栏常驻 + 实时心跳**：顶部菜单栏常驻图标与最短剩余天数（如 `6d`），下拉面板展示「守护运行中 · 下次检查倒计时」与 iPhone 无线在线状态，一眼确认后台正常值守。
- **三路自动触发续签**：除定时巡检外，原生监听 **Mac 休眠唤醒**与 **Wi-Fi 局域网恢复**，手机回到同一局域网即自动串行排队续签并无线覆盖安装（保留 App 全部本地数据与登录态）。
- **个人真机实用控制台**：
  - **已装自签 App 透视**：实时列出手机上全部个人自签 App 与免费 3 App 槽位占用，支持一键**远程启动**或**远程卸载**腾出名额。
  - **证书与描述文件体检**：展示本机 Keychain 代码签名证书到期日及全部 `.mobileprovision` 描述文件，支持一键清理已过期文件。
  - **便捷项目管理**：直接选择 `.xcodeproj` 自动识别显示名、Scheme、Bundle ID、Team ID 与本地 SPM 缓存目录。
- **零第三方侧载工具 & 安全回滚**：直连 Xcode 与 `xcrun devicectl`，不占用免费 3 App 名额；轮换旧描述文件前自动备份，编译或校验失败立即原样还原。

## 安装与更新

```bash
bash scripts/install-macos-local.sh
```

脚本会依次执行单元测试、Release 构建、图标生成、`.app` 组装与 Ad-hoc 自签名、原子替换 `/Applications/SignPulse.app`，并启用单一登录常驻 LaunchAgent（`dev.signpulse.app`）。

## 数据与日志

- 配置与状态：`~/Library/Application Support/SignPulse/`（`config.json`、`state.json`）
- 增量构建缓存：`~/Library/Caches/dev.signpulse.app/DerivedData/`
- 运行日志：`~/Library/Logs/signpulse.log`
