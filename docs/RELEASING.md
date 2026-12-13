# Signing and notarization · 签名与公证

Building from source only requires [the local build instructions](../README.md#build-and-run). These steps are for maintainers distributing a Developer ID build outside the Mac App Store. No script publishes to GitHub.

## 在这台 Mac 上公证

1. 确认已生成对应版本的签名候选包。若尚未生成，在项目根目录运行 `Scripts/package.sh`。再次打包会生成新的签名和提交内容。
2. 首次使用时，在启用了双重认证的 [Apple 账户](https://account.apple.com/) 中，打开「登录和安全 → App 专用密码」，为 Harness Desk 生成一个专用密码。请使用签名团队所属的开发者账号。参见 [Apple 操作说明](https://support.apple.com/zh-cn/102654)。
3. 在访达双击 [Notarize.command](../Scripts/Notarize.command)。首次配置时输入 Apple 账户邮箱，随后在 `notarytool` 的隐藏提示中输入 **App 专用密码**。请勿使用 Apple 登录密码，也不要把密码发进聊天或写进脚本。工具验证后会把名为 `HarnessDesk` 的配置保存在钥匙串中。
4. 脚本向 Apple 提交签名 ZIP 并等待结果。收到 `Accepted` 后，它会给 App 装订票据、重新压缩、解压验证，最后在访达显示 `dist/releases/<版本>/` 中的 ZIP。公开二进制包时使用这个文件及其 `.sha256`。签名信息可以显示证书持有者姓名和 Team ID。
5. 超时后再次双击即可查询原提交。若 Apple 返回 `Invalid`，查看终端指出的本地 `log.json`，修正后重新打包。凭据失效时按下文的命令重新保存。

公证针对提交的二进制版本。源码可单独发布。公证不会自动授予辅助功能权限。正式版使用固定的应用标识和开发团队，升级时应从同一位置启动。macOS 仍可要求重新授权。

## Build a release candidate

Use Xcode and a valid **Developer ID Application** identity with its private key. Set the Apple Team ID once in an ignored, plain-text file. The following example prompts for the ID.

```sh
mkdir -p .local
read -r team_id
printf '%s\n' "$team_id" > .local/team-id
swift test
Scripts/package.sh
Scripts/test-signing.sh
```

Alternatively, set `HARNESS_TEAM_ID` in the environment. If it conflicts with the local pin, packaging stops. The signing script requires exactly one matching identity, checks the bundle ID `dev.smart.HarnessDesk`, the signing team, hardened runtime, secure timestamp and designated requirement, and compares signatures with a previous build when present. A failed check stops the build. The script never falls back to ad hoc signing.

The signed app and upload ZIP are under `dist/candidates/<version>/`. Use `HARNESS_OUTPUT` consistently in both scripts to override the candidate directory. Signing requires network access for the secure timestamp. The app executable is stripped of its debug map before signing. The developer's certificate identity remains visible in the signed product.

## Submit and verify

The Finder shortcut above handles initial setup. The equivalent terminal commands below save or replace a profile and then submit the candidate. Enter the app-specific password only in Apple's secure prompt. Keep the credentials in Keychain.

```sh
xcrun notarytool store-credentials HarnessDesk \
  --apple-id "developer@example.com" --team-id "$(cat .local/team-id)"
Scripts/notarize.sh
```

To use an existing profile with a different name, run `HARNESS_NOTARY_PROFILE="MyProfile" Scripts/notarize.sh`. Only the verified candidate ZIP is submitted. The script records the submission ID under `.build/notary/<zip-sha256>/`. Keep that directory and the exact candidate ZIP when retrying a timeout or a stapling failure.

On acceptance, the script attaches Apple's ticket to the app, builds a fresh ZIP and tests an extracted copy with `codesign`, `stapler validate`, `syspolicy_check distribution` and `spctl`. Verify the final checksum in `dist/releases/<version>/` with `shasum -a 256 -c HarnessDesk-<version>.zip.sha256`, substituting the version number. Test first launch on a separate Mac before distributing.

Apple documents [Keychain profiles](https://developer.apple.com/documentation/technotes/tn3147-migrating-to-the-latest-notarization-tool) and the [command-line notarization workflow](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow).

## Optional checks

The standard suite uses temporary fixtures. `HARNESS_LOCAL_CHECK=1 swift test` additionally reads real local session data and prints counts. It assumes recent activity in all four supported clients. Keep this out of CI.

```sh
Scripts/package.sh --local
Scripts/build.sh
.build/debug/HarnessDesk --sort-smoke
.build/debug/HarnessDesk --guide-smoke
```

The sort check uses isolated preferences and needs four installed clients. The guide check uses a private pasteboard and the local app bundle. Add `--preview-settings` to show the guide with System Settings. To exercise real window management with two temporary windows, use `Scripts/fixtures.sh` and then `.build/debug/HarnessDesk --smoke` with Accessibility enabled. These checks require a graphical macOS session. Debug commands are excluded from release builds.
