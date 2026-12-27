# 狮山通

四川师范大学校园服务 HarmonyOS NEXT 客户端：课程表（教务/临时加课/本周不上/桌面卡片）、成绩、考试、空闲教室、图书馆、淋浴、饮水、智能用电、一卡通等。

## 下载安装包

前往 [Releases](https://github.com/JX4958/Sicnu-for-harmoney/releases/latest) 页面下载最新安装包：`SicnuJw-v2.0.hap` 为已签名版本可直接安装，`SicnuJw-v2.0-unsigned.hap` 为未签名版本（如需自行重签名详见 Release 说明）。

## 构建未签名安装包

Windows 下直接双击运行根目录 `build-unsigned.bat`（默认寻找 `D:\studio\DevEco Studio`，也可通过环境变量 `DEVECO_HOME` 指定安装目录），产物输出到 `entry/build/default/outputs/default/` 与 `dist/`。

当前仓库保持无签名配置（`build-profile.json5` 中 `signingConfigs` 为空），不包含任何私钥或证书，分发后请使用自己的华为开发者账号签名安装。
