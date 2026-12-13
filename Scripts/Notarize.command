#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
source Scripts/signing.zsh
print "即将把签名版 Harness Desk $harness_version 提交给 Apple 公证。不会上传源码或发布到 GitHub。"
print "首次配置需要 Apple 账户邮箱和 App 专用密码。后续使用钥匙串中的公证配置。"
if ! Scripts/notarize.sh --interactive; then
    print -u2 "公证未完成。请查看上面的提示。再次运行可继续处理同一份提交。"
    exit 1
fi
print "公证和分发验证已通过，正在访达中显示最终压缩包。"
/usr/bin/open -R "$PWD/dist/releases/$harness_version/HarnessDesk-$harness_version.zip"
