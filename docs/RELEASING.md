# 发布检查

## 发布源码前

- [ ] 确认维护者有权以 Apache 2.0 发布原创部分及随附标识，第三方来源见[依赖核验](DEPENDENCIES.md)。不能把先前私有版本整库改为公开。仅从独立的社区源码仓库开始，检查全部分支、标签、对象、作者邮箱及工作流。
- [ ] 在根目录执行下列命令。逐项审查新增文件与依赖来源。自动扫描用于拦截常见错误，不能替代权属和隐私审查。
- [ ] 首发前确定仓库归属和公开许可，开启私密漏洞报告，配置受保护分支及只读 CI 权限。不要把真实证书或发布密钥交给 PR 任务。公开操作和版本标签由维护者单独决定。
- [ ] 从待发布提交导出全新副本构建，比较源码包与提交树。将校验和、已知局限、支持机型及未测项写入发布说明。禁止上传私有 Git 历史、用户截图、测试输入、临时签名包或维护者底稿。

```zsh
git status --short
git fsck --strict
python3 Tools/audit.py
python3 Tests/AuditChecks.py
./build.command
python3 Tools/audit.py --app "build/WattLens Community.app"
zsh Tools/replay.zsh
```

[测试说明](../Tests/ValidationNotes.md)列出了需要真实硬件和图形会话的检查。提交前记录 macOS 13 运行结果、Intel 与 Apple Silicon 覆盖、无电池设备、插拔、休眠恢复、真机长测和能耗。模拟与部署目标检查分别记录。

## 分发应用前

本地构建只输出测试产物。对外分发应用时，明确真实的团队、包标识和更新域名，使用 [Developer ID 与 Apple 公证](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution)。应用包含硬件相关接口，Mac App Store 渠道需单独评估 [审核规则](https://developer.apple.com/app-store/review/guidelines/)。公证、App Store 审核和发布源码是独立步骤。

可选更新构建使用完整 Xcode、Node.js 和固定 Sparkle SDK。通过 `Tools/fetch-updates.zsh` 下载到仓库外的新目录。下列配置只用于维护者环境。

| 变量 | 用途 |
| --- | --- |
| WL_SPARKLE | 已核对 SHA-256 的开发包目录 |
| WL_ORIGIN | HTTPS 站点根地址，演练限定 .invalid 域名 |
| WL_BUNDLE_ID | 自有基础标识，脚本自动追加 .community |
| WL_UPDATE_PUBLIC_KEY / WL_UPDATE_PRIVATE_KEY | Ed25519 公钥及仓库外私钥文件路径，正式与测试严格分离 |
| WL_PREVIOUS_BUILD | 上一构建号，需严格递增 |
| WATTLENS_SIGN_IDENTITY / WL_NOTARY_PROFILE | Developer ID Application 身份及钥匙串公证配置，仅正式发行使用 |

`zsh Tools/release.zsh --local-feed "$NEW_DIRECTORY"` 使用临时签名、演练密钥和测试域名，生成本地 ZIP、DMG、签名 appcast 与发布摘要。该命令不部署服务器。仅在授权正式送审时才可切换到 `--notarize`，此操作会向 Apple 提交应用和磁盘镜像。

正式包需验证签名、加固运行时、票据、Gatekeeper、最低系统、快捷指令注册、更新及回退。使用隔离的另一台 Mac 检查首次启动及用户数据。仅允许社区频道订阅自己的签名清单，禁止把演练公钥带入正式版本。服务端、支付和支持者数据均不属于社区源码。
