# PVE-Manager-Status
为你的 ProxmoxVE 节点概要页面添加扩展的硬件监控信息

无论是小型 HomeLab 还是多节点的大型集群, 借助 PVE-Manager-Status 让你对当前服务器硬件状态了如指掌!

PVE-Manager-Status 是一款强大的开源脚本工具, 通过实时基于动态色彩的关键指标显示, 帮助你直观的了解服务器各项硬件的负载和温度, 从而轻松掌握设备的实时运行状态以确保其稳定高效.

<img width="1120" height="699" alt="image" src="https://github.com/user-attachments/assets/51224701-a763-4b14-9951-5990f7e22901" />

## 免责声明

在任何正式或关键的生产环境中, 未经完整测试与评估, 严禁直接部署和运行本工具. 在使用本工具之前, 务必对代码进行详尽的审阅, 充分理解其运行机制, 使用该工具后的风险由您自行承担.

## 包含的功能

- 为ProxmoxVE Web 管理界面的节点概要中添加各项硬件的实时监控信息.
- 根据各项硬件的温度和负载, 使用红黄绿色从高到低来显示各项参数的数值.
- 支持识别多块 NVMe 硬盘, 并根据寿命和压力负载显示动态色彩指标.
- 完善 zh-CN 本地化, 修复中文环境下缺失的部分翻译.

## 如何使用

> [!NOTE]
> 以下命令将安装最新的正式版本, 推荐绝大多数用户使用.
>
> 请通过 ssh 以 root 身份连接你的 Proxmox VE 节点, 并执行以下操作:

```
bash -c "$(curl -fsSL https://raw.githubusercontent.com/MiKing233/PVE-Manager-Status/main/pve-manager-status.sh)"
```

脚本执行完成后, 请使用 <kbd>Ctrl</kbd> + <kbd>Shift</kbd> + <kbd>R</kbd> (Windows / Linux) 刷新浏览器 Proxmox VE Web 管理页面缓存.

对于 macOS 请使用 <kbd>Command</kbd> + <kbd>Shift</kbd> + <kbd>R</kbd> (Chrome) 或 <kbd>Command</kbd> + <kbd>Option</kbd> + <kbd>R</kbd> (Safari) 刷新页面缓存.

若要安装特定版本, 请在项目 Releases 页面选择安装. 

<br>

> [!WARNING]
> dev 分支包含尚未正式发布的最新功能及各项改进, 我们欢迎大家参与开发预览版本的测试与体验, 并通过 GitHub Issues 反馈发现的问题.
>
> 请注意, dev 分支中的功能及改进可能尚未经过完整的测试与验证, **请勿在任何正式或关键的生产环境中安装 dev 分支的版本!**

```
bash -c "$(curl -fsSL https://raw.githubusercontent.com/MiKing233/PVE-Manager-Status/dev/pve-manager-status.sh)"
```

<br>

> [!IMPORTANT]
> 若此时可以看到 PVE-Manager-Status 带来的扩展硬件监控信息, 但无法看到风扇转速信息, 这代表 sensors 命令输出中不包含风扇转速信息, 你可能需要安装额外的传感器驱动包. 不同厂商不同设备间使用的接口都可能有所不同, 在此无法一概而论.

对于使用 IT87 系列传感器的设备, 使用以下命令安装传感器驱动包 it87-dkms_1.0.63-1_all.deb

```
wget -O /root/it87-dkms_1.0.63-1_all.deb https://raw.githubusercontent.com/MiKing233/PVE-Manager-Status/main/it87-dkms_1.0.63-1_all.deb && apt install /root/it87-dkms_1.0.63-1_all.deb && rm -f /root/it87-dkms_1.0.63-1_all.deb
```

安装完成后, 重启系统并再次检查风扇转速信息.

<br>

## 已知问题

- SATA 硬盘监控的代码实现部分, 未经过任何形式的测试, 也许完全不起作用, 我目前没有能够使用 SATA 硬盘的 x86 设备无法对这部分进行测试.

## 未来计划

- 暫無.

## 相容性

- 适用基于 Debian 12 "bookworm" 的 Proxmox VE 8 与基于 Debian 13 "trixie" 的 Proxmox VE 9.
- 针对 Proxmox VE 7 等旧版环境之可用性未经实际测试, 请谨慎使用本项目. 您需要在拥有root权限的节点上运行该工具执行修改.
- 在将本项目用于实际环境前, 务必先在测试环境进行测试, 若修改后遇到问题请通过下面的命令重装相关软件包以恢复被修改的文件至默认配置.
```
apt install --reinstall pve-manager pve-i18n
```

## 贡献

欢迎您的贡献! 如果您有任何改进或调整, 请 Fork 代码库并提交拉取请求.

## 联系与反馈

如果您遇到任何问题或有任何建议, 请在 GitHub 代码库中提交问题.

## 致谢

感谢以下来源和社区贡献, 本项目的诞生离不开源自这些来源和贡献:

- https://github.com/a1wong/it87
- https://github.com/shidahuilang/pve
- https://github.com/xiangfeidexiaohuo/pve-diy
- https://bbs.x86pi.com/thread?topicId=20
- https://community-scripts.github.io/ProxmoxVE
- https://github.com/community-scripts/ProxmoxVE
- https://github.com/proxmox/pve-manager
- https://github.com/Debian

## 贡献者

<a href="https://github.com/MiKing233/PVE-Manager-Status/graphs/contributors">
  <img src="https://contrib.rocks/image?repo=MiKing233/PVE-Manager-Status" />
</a>

## 许可证

本项目为开源项目, 遵循 MIT License.

这些代码按"原样"提供, 不提供任何担保, 也不授予任何权利. 您有责任安全地使用本工具, 并遵守软件许可协议的条款.

## 请我喝杯咖啡

捐赠是本项目唯一的收入来源, 如果您愿意支持这个项目, 这将帮助该项目走得更远! 感谢您的支持!
- https://donate.mknetwork.net

### 如果你喜欢这个项目, 请不要吝啬您的 Star 🌟
[![Star History Chart](https://api.star-history.com/chart?repos=miking233/pve-manager-status&type=date&legend=bottom-right)](https://www.star-history.com/?repos=miking233%2Fpve-manager-status&type=date&releases=&legend=bottom-right)

Enjoy a better Proxmox VE experience!
