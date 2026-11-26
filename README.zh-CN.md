# MiniStats

[English](README.md) | 简体中文

一款轻量的原生 macOS 菜单栏系统监控工具。CPU、内存、网络速率、磁盘 I/O
一眼可见，点击即可查看每个进程的明细。纯 Swift 实现，零第三方依赖，无需
特权辅助程序。

<p align="center">
  <img src="docs/screenshots/app-icon.png" width="128" alt="MiniStats 应用图标" />
</p>

## 功能特色

- **四项菜单栏指标** —— CPU 使用率、内存压力、网络上下行速率、磁盘读写
  速率，以紧凑的固定宽度模板图绘制，数值变化时菜单栏不会抖动。
- **进程级详情弹窗** —— 点击任意分段即可查看排名靠前的进程，每 2 秒实时
  刷新，带汇总数据与对齐的数字列。过长的进程名就地截断，鼠标悬停时显示
  完整名称。
- **进程管理** —— 通过内置的 Kill 按钮终止异常的用户进程。系统守护进程、
  其他用户的进程以及 MiniStats 自身受保护，不显示该按钮。
- **可配置的监控项** —— 右键菜单栏即可独立开关每个指标。停用某监控项会
  立即释放其采样器并停止所有相关系统调用（例如关闭网络监控后绝不会拉起
  `nettop`）。
- **开机启动** —— 在设置菜单中勾选一项即可通过系统 `SMAppService` 完成
  注册，登录后 MiniStats 自动启动；无需守护进程或特权安装器。
- **菜单栏 Agent** —— `LSUIElement` 应用，不显示 Dock 图标；模板渲染会
  自动适配浅色与深色菜单栏。
- **小巧安静** —— 常驻内存约 15 MB，空闲 CPU 占用基本为 0%。
- **通用分发** —— 同一个 SwiftPM 工程分别构建 Apple Silicon（`arm64`）
  与 Intel（`x86_64`）磁盘镜像。

## 截图

> 以下截图中的进程名均为合成数据并经过刻意脱敏，真实进程数据不会离开
> 你的电脑。

### 菜单栏

<p align="center">
  <img src="docs/screenshots/status-bar.png" alt="菜单栏分段" width="502" />
</p>

### 设置菜单

<p align="center">
  <img src="docs/screenshots/settings-menu.png" alt="右键设置菜单" width="360" />
</p>

### CPU 详情

<p align="center">
  <img src="docs/screenshots/detail-cpu.png" alt="CPU 进程级详情" width="380" />
</p>

### 内存详情

<p align="center">
  <img src="docs/screenshots/detail-memory.png" alt="内存进程级详情" width="380" />
</p>

### 网络详情

<p align="center">
  <img src="docs/screenshots/detail-network.png" alt="网络进程级详情" width="380" />
</p>

### 磁盘详情

<p align="center">
  <img src="docs/screenshots/detail-disk.png" alt="磁盘进程级详情" width="380" />
</p>

## 系统要求

- macOS 13 Ventura 或更高版本
- Apple Silicon 或 Intel 芯片的 Mac

## 安装

1. 从 [Releases](https://github.com/) 页面下载与你的 Mac 匹配的磁盘镜像：
   - `MiniStats_arm64_<版本号>.dmg` —— Apple Silicon
   - `MiniStats_x86_64_<版本号>.dmg` —— Intel
2. 打开镜像，把 **MiniStats** 拖入 `Applications`（应用程序）文件夹。
3. 启动 MiniStats，它只会出现在菜单栏中。

应用采用 ad-hoc 签名。首次启动若被 Gatekeeper 拦截，可右键点击应用选择
**打开**，或在 **系统设置 → 隐私与安全性** 中放行。

## 使用方法

- **左键点击**菜单栏分段，打开对应指标的进程级弹窗；点击其他分段可切换，
  再次点击当前分段则关闭。
- **右键点击**菜单栏，可开关监控项、启用 **开机启动（Launch at Login）**
  或退出应用；菜单顶部显示当前版本号。
- 鼠标悬停在被截断的进程名上，可通过提示气泡查看完整路径/名称。
- 使用 **Kill** 按钮向你自己的进程发送 `SIGTERM` 信号。

## 从源码构建

环境要求：Xcode 命令行工具与 Swift 5.9+。

```sh
# 调试构建与完整单元测试
swift build
swift test

# 构建两个架构的发布版 App 与压缩磁盘镜像
./build.sh
```

`build.sh` 会重新生成应用图标、交叉编译两个架构，并产出：

```
build/MiniStats_arm64.app
build/MiniStats_arm64_0.1.0.dmg
build/MiniStats_x86_64.app
build/MiniStats_x86_64_0.1.0.dmg
```

常用覆盖参数：

```sh
ARCHS="arm64" ./build.sh                         # 仅构建单一架构
MARKETING_VERSION=1.2.3 BUILD_NUMBER=42 ./build.sh
```

文档截图由测试套件以无头方式渲染生成：

```sh
MINISTATS_GENERATE_SCREENSHOTS=1 swift test      # 输出到 docs/screenshots/
```

推送带版本号的 tag 或手动触发工作流时，`.github/workflows/release.yml`
会自动发布 GitHub Release。

## 隐私说明

MiniStats 不发起任何网络请求、不收集任何分析数据，也不需要特殊权限或
entitlement。所有读数均来自 macOS 公开接口：`host_processor_info` /
`host_statistics64`、IOKit 存储统计、`getifaddrs`、libproc 进程信息，
以及用于进程级网络字节数的系统 `nettop` 工具。

## 许可证

[MIT](LICENSE)
