# 社区版 4.0 的回归检查

在社区版源码根目录运行，使用本机的 Xcode、Node.js 24 和 Python 3.10 或以上。测试不会安装或替换 WattLens。

## 历史记录

`zsh Tools/replay.zsh` 生成 129,601 条模拟记录。每 2 秒一条，以本地日历拆分 72 小时的区间。检查 24 小时原始采样保留、分钟和小时聚合、两次重开、缺测、趋势和总电量。真实经过的时间只用于数据库清理，模拟数据不会留在日常库中。

用 3.4.3 和当前版本的源码各构建一次相同的读取程序。OLD_TREE 指向已审查的旧源码目录，SNAPSHOT 指向离线备份。仅在本机使用有权访问的副本。临时目录会被删除。

```zsh
set -e
scratch="$(mktemp -d -t wl-check)"
trap 'rm -rf "$scratch"' EXIT
mkdir "$scratch/old" "$scratch/new"
zsh Tools/build-upgrade-check.zsh "$OLD_TREE" "$scratch/old"
zsh Tools/build-upgrade-check.zsh "$PWD" "$scratch/new"
python3 Tests/upgrade.py "$SNAPSHOT" "$scratch/old/read-check" "$scratch/new/read-check"
```

此严格检查面向没有待重试写入的 3.4.3 备份。会按现有的滚动保留期比较存储内容，对应的分钟、小时聚合仅允许加入一条新测试记录。发现旧数据不完整时需要人工检查。旧配置通过自定义布局样本往返验证，未访问真实偏好。损坏的待写记录、占用与故障重试测试随 build.command 自动执行。

## 供电复测与界面

运行 `zsh Tools/check.zsh --checkup-only` 和 `WATTLENS_LANGUAGE=en zsh Tools/check.zsh --navigation-only`。复测校验独立线缆标记、充电器规格、连接接口、起始电量、温度、有效采样和最终一帧的接口错误。缺少独立标记的旧报告仍可读取。选中记录后测试列表发生变化时必须保持原选择，过期后明确提示。缺风扇读数的机器临时替换面板指标，读到 0 rpm 后恢复。有意修改布局仍按用户所选保存。

## 更新器

```zsh
scratch="$(mktemp -d -t wl-update)"
trap 'rm -rf "$scratch"' EXIT
zsh Tools/fetch-updates.zsh "$scratch/SparkleKit"
python3 Tests/update-path.py "$scratch/SparkleKit"
```

使用校验过的 Sparkle 2.11.0，生成一次性 Ed25519 测试密钥和独立的 Probe.app，仅访问 127.0.0.1 的随机端口。篡改清单、跨应用签名清单、改动 ZIP、下载中断和主动取消都必须阻止安装并保留旧版。正常路径必须下载、安装、重新启动且通过签名校验。Probe 的 HTTP 配置与自动应答仅供测试，未链接进 WattLens。正式应用更新必须使用 HTTPS 并绑定应用标识，清单与安装包分别验签。详见 [Sparkle 配置文档](https://sparkle-project.org/documentation/customization/)。

真实应用的签名清单演练使用 Tools/release.zsh 的 --local-feed 模式。需要准备独立密钥及 .invalid 地址，产物不可对外发布。公开发行还需要 Developer ID 签名、Apple 公证、实际域名和已获批准的发布环境。

## 同机型开销对照

```zsh
set -e
scratch="$(mktemp -d -t workload)"
trap 'rm -rf "$scratch"' EXIT
mkdir "$scratch/old" "$scratch/new"
zsh Tools/build-workload.zsh "$OLD_TREE" "$scratch/old"
zsh Tools/build-workload.zsh "$PWD" "$scratch/new"
python3 Tests/compare-workloads.py "$scratch/old/workload" "$scratch/new/workload" ./smoke.jsonl --smoke
```

OLD_TREE 指向 3.3.0 源码。去掉 --smoke 并使用新的结果文件名，会按 2 分钟预热、10 分钟记录、交替 3 轮执行全部五个场景，约 6 小时。可用 --scene 选择 menu、disk-closed、overview、temperature 或 ports，--rounds 指定轮数。保持显示器、供电、系统版本、温度和外接配件条件一致。仅使用自动创建的测试目录，场景结束后自动删除，但异常中断时系统临时目录可能保留本机数据。

- 统计的是被测进程的单核 CPU 占比、中断和封装空闲唤醒、磁盘读写、物理内存和驻留内存。按 2 秒抽样一次主线程调度延迟及内存。应用窗口在后台显示时，系统可能根据遮挡情况调整绘制。
- 采样间隔是实际记录时间的差值，窗口边界最多可能多或少一次。检查每轮最大间隔和 95 分位误差。短测适合确认流程，不能据此断定长期功耗有变化。写入量会受批量提交周期影响。


## 独立后台实测

在源码目录执行 `zsh Tools/soak.zsh --smoke`，预热后以真实时间观察 122 秒。使用 `--24h` 或 `--72h` 分别运行一天或三天。每次只选一个时长。在供电、显示器、外设和睡眠条件可控的专用机器上运行，退出其他 WattLens 实例。程序不会主动阻止机器睡眠或改变系统设置。留出临时文件空间。若想保留汇总，可将标准输出重定向到一个新文件。

使用单独的临时目录、真实传感器和应用原有计时器。每 30 秒归集自上次检查以来的采样时刻，每 30 分钟输出进展。结束时关闭采样并重开数据库，对照保留期内应存在的时间点、最后一条读数和分日累计。输出只含进度和汇总，不含读数、进程名或机身标识。正常退出时清理临时数据。被强制终止的程序可能在临时目录留下文件。

检查包括 2 秒采样误差的 95 分位不超过 0.20 秒、最大间隔不超过 3 秒、首尾时间窗最多差一次采样、运行时长和唤醒时长偏差小于 3 秒，以及重开后缺失、超期、异常和多余记录均为零。长测还检查实际跨日。中途睡眠、系统时间跳变或没有快速读数都可能使连续采样校验失败。应记录实际条件，另用睡眠场景核对断点。短测和模拟回放均不能替代长测。
