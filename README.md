# VoiceKey

轻按 DJI Mic Mini 2 的配对键，在 Mac 上开始语音输入。说完再按一下，文字留在当前输入框，等你检查后发送。

**[下载 VoiceKey 0.4.1 · DMG](https://github.com/iamzifei/voicekey/releases/download/v0.4.1/VoiceKey-0.4.1.dmg)**　·　[动态演示](https://jamesai.dev/product.html?p=voicekey)　·　[设置与故障排查](Docs/VoiceKey.zh-Hans.md)　·　[校验文件](https://github.com/iamzifei/voicekey/releases/download/v0.4.1/VoiceKey-0.4.1.dmg.sha256)

[![VoiceKey 的试按界面，点此播放演示](Docs/VoiceKey.webp)](https://jamesai.dev/product.html?p=voicekey)

An open-source macOS menu bar utility for triggering dictation with the pairing button on a DJI Mic Mini or Mini 2 transmitter via the USB receiver. Speech recognition is handled by your input method. The app interface is in Simplified Chinese.

**0.4.1**　点菜单栏麦克风，在面板右上角暂停或继续监听。设置窗口用 macOS 原生工具栏切换「设备」「快捷键」「试按」。试按时按 Esc 即可回到原页。

## 从第一次按键开始

适用于 **Apple 芯片、macOS 26 或更新版本**。需要 DJI Mic Mini 或 Mini 2 发射器、带拨轮的 USB 接收器（2CA3:4011）和支持快捷键开关语音输入的输入法。不同型号接收器和 Mini 2 蓝牙直连未经验证。

1. 打开已签名、已公证的 DMG，把 **DJI VoiceKey** 拖入「应用程序」，从那里打开。升级时先退出旧版，系统可能要求重新授权。
2. 用数据线接入接收器，点菜单栏麦克风图标，选择「设置 → 设备 → 仅 USB」。根据系统提示允许「输入监控」和「辅助功能」。USB 无需安装驱动。
3. 在输入法的麦克风设置里选 **Wireless Mic Rx**。在 VoiceKey 里选豆包输入法、微信输入法或自定义快捷键，和输入法的免按语音快捷键保持一致。麦克风权限由输入法申请。
4. 进入「试按」，轻按发射器上方的配对键，看到「USB 实体键」后结束试按。点击屏幕上的麦克风只能预览映射，演示视频采用这种模式。
5. 将光标放到空白文稿，按一次开始说话，等输入法显示录音提示，说完再按一次。可为 Codex、Rex、微信分别指定单击动作。

**只需单击。** 快速连按可能改变硬件连接模式，电源键没有可靠的独立 USB 事件。请勿依靠双击、三击或长按。出现撤销提示时，3 秒内再按一次会发出 ⌘Z。要继续听写，先等提示消失，也可在「快捷键」中关闭提示。

## 权限和隐私

输入监控用于识别指定 USB 接收器的按键。辅助功能用于检查焦点、发送快捷键，以及在启用撤销提示时判断字符数是否增加。VoiceKey 无需读取输入原文或剪贴板。实际录音、转写及其数据处理由所选输入法负责。密码框、安全输入或不接受模拟按键的软件可能无法使用。

## 从源码构建

在 Apple 芯片 Mac 上安装 macOS 26 SDK 和 Swift 6.2 或更新版本，然后执行以下命令。

```sh
git clone https://github.com/iamzifei/voicekey.git
cd voicekey
./Scripts/build.sh voice
swift test --disable-keychain --no-parallel
./Scripts/verify.sh
```

产物位于 `build/Products.noindex/DJI VoiceKey.app`。请保留 `voice` 参数，默认构建目标用于上游兼容测试。源码构建默认使用本地签名。请勿同时运行上游应用和 VoiceKey。

## 开源与致谢

基于 [Misakago/dji-vibe-mic · 60aa228](https://github.com/Misakago/dji-vibe-mic/tree/60aa22836f9722828417f482ea733c8d7becd43d)，保留原作者的 [MIT 许可](LICENSE)。VoiceKey 的修改同样以 MIT 许可发布。[Google liblc3](Vendor/liblc3/UPSTREAM.txt) 遵循 [Apache 2.0 许可](Vendor/liblc3/LICENSE)。[协议参考](Docs/Protocol.md)。

本项目由社区独立维护，与 DJI、豆包及微信无隶属或合作关系。品牌及商标归各自权利人所有。
