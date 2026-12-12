# Kota 使用说明

Kota 是原生 macOS 菜单栏工具。首屏把已接入的服务放在一起；点底部可展开今日、本月 Token 以及分模型统计。

在 Apple 芯片、macOS 26+、安装 Xcode 26+ 的 Mac 上运行 `./build.sh`，然后打开 `build/Kota.app`。点弹窗底部「中文 / EN」立即切换，Kota 会记住选择。正式版只显示可读取的账户与本机用量，文档截图使用独立开发构建的示例数据。本地构建签名仅用于本机，未公证。不会设置开机启动。

- Codex 使用已登录的官方 CLI 读取额度，Token 取自本机日志。
- Claude Code 没配置状态栏时不会显示额度；没有可统计的本机记录时 Token 显示「未采集」。
- Antigravity 读 agy 的 Gemini Models 额度组。不会把它当 Gemini 网页或手机 App 额度，也不会用百分比估算 Token。
- 今日、本月按 Mac 本地日期统计。汇总不是全账号数据，也不是账单。

## Claude Code 额度（可选配置）

把编译好的 Kota.app 放入「应用程序」。若尚无自定义状态栏，把以下字段合并到 Claude Code 用户设置，保留其他配置。若已有状态栏，请保留原脚本，把同一份 stdin JSON 同时传给下面的命令，不要覆盖原配置。

```json
{
  "statusLine": {
    "type": "command",
    "command": "/Applications/Kota.app/Contents/MacOS/Kota --capture-claude-statusline"
  }
}
```

一次正常的 Claude Code 响应后，再刷新 Kota；未提供额度字段的套餐或会话不显示数值。参考 [Claude Code 状态栏文档](https://code.claude.com/docs/en/statusline)。

## 其他服务

打开弹窗底部「接入账号」，从未接入的服务中选择。Codex 和 Antigravity 用本机 CLI 登录，Claude Code 有可复制的状态栏配置；OpenCode Go 和 DeepSeek 则分别验证自己的 API Key。OpenCode Go 的 5 小时和每周额度与其他订阅对齐，点账号名展开账单月；DeepSeek 显示币种和总余额，点开可看赠送和充值余额。两者不计入 Token 汇总。验证通过才写入 macOS 本机钥匙串，可随时换 Key 或断开。查询不发送模型请求。
