<h1 align="center">
  <img src="./PicoVPN/Assets.xcassets/Assets/AppIcon.appiconset/128.png" alt="PicoVPN Icon" width="200">
  <br>PicoVPN<br>
</h1>

<p align="center">
  <em>⚡️ PicoVPN is an iOS VPN client powered by Xray-core and NetworkExtension framework. It provides a lightweight and efficient VPN solution for iOS devices.</em>
  <br />
  <a title="Available on TestFlight" href="https://testflight.apple.com/join/ptyJqfbh" >
    <img alt="Available on TestFlight" src="https://img.shields.io/badge/Available_on-TestFlight-blue?logo=apple&logoColor=white" />
  </a>
</p>

----

## Features

- Built on Xray-core engine
- Integrated with Apple's NetworkExtension framework
- Multiple proxy protocol support
- Clean and intuitive user interface
- Stable connection performance
- Low memory footprint

## Packet tunnel resource budget

The packet tunnel requests a 32 MiB Go soft memory budget and a 60-second
default idle-session timeout. This leaves headroom for the forwarding layer
and other native memory. Explicit idle policies are preserved; no periodic
forced GC is introduced. The Go limit is not an operating-system memory cap,
so real-device testing under concurrent TCP/UDP traffic remains necessary.

## Screenshots

<table>
<tr>
<td><img src="screenshots/001.png" /></td>
<td><img src="screenshots/003.png" /></td>
<td><img src="screenshots/002.png" /></td>
<td><img src="screenshots/004.png" /></td>
<td><img src="screenshots/005.png" /></td>
</tr>
</table>

## License

This project is licensed under the [GPLv3 license and specific limitations](https://github.com/lsongdev/.github/blob/main/LICENSE.md).

本项目没有在 App Store 上架, 也禁止任何人将本项目发布到 App Store, 代码仅供研究学习使用, 禁止任何未授权的商业行为。