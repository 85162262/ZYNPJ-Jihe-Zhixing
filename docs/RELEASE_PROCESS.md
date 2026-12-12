# 发版流程（固定动作，每次一样）

从 2.1.41 起，发版固定走这条路。其中「打包补 plist」和「更新软件源」已经写进 CI，不需要人工补包；人工只做版本号、发 Release、核对。

## 0. 两条硬规则

1. **不许绕过打包步骤**：`build-zyjpj.yml` 的 `Package IPA` 会在 `zip` 前遍历 `Payload` 下所有 `.appex` / `.framework`，补齐 `CFBundleExecutable` / `CFBundlePackageType`（appex 还补 `CFBundleIdentifier`），然后**断言**，缺任何一个键构建直接失败。
   - 之所以有这一步：TrollStore 装包时 `ldid -s` 递归签名嵌套 bundle，读到缺 `CFBundleExecutable` 的 `.appex` 就 `exit(1)`，TrollStore 报 **175 · Failed to sign the app**。2.1.35 / 2.1.36 就是栽在这。`173` 才是 ldid 未安装，别搞混。
2. **Release 一发布，软件源必须自动跟上**：`.github/workflows/update-altstore-source.yml` 监听 `release: published/edited/deleted`，重跑 `scripts/build_altstore_source.py`，有 diff 就由 bot 提交到 `main`，并用断言确认「最新 Release 已在源里」。

## 1. 改版本号

两个文件都要改，别只改主 App：

- `JiheDrive/Info.plist` → `CFBundleShortVersionString` / `CFBundleVersion`
- `JiheDriveWidget/Info.plist` → 同上（历史上这里漏改，停在过 `1.35.11 (253)`）

版本对：2.1.38=46、2.1.39=47、2.1.40=48、2.1.41=49，依次 +1。

## 2. 提交并起构建

```powershell
git checkout -b release/x.y.z      # 已是该分支就直接用
git commit -am "x.y.z: <一句话>"
git push -u origin release/x.y.z
gh workflow run build-zyjpj.yml --ref release/x.y.z
gh run list --workflow build-zyjpj.yml --limit 1
```

`macos-15-intel` 大约 25 分钟。产物 artifact 名 `ZYNPJ-Jihe-v2-unsigned-ipa`，里面是 `ZYNPJ-Jihe-v2-unsigned.ipa`。

## 3. 取包、改名、校验

```powershell
gh run download <run_id> -n ZYNPJ-Jihe-v2-unsigned-ipa -D build<N>   # 必须在仓库目录内
copy build<N>\ZYNPJ-Jihe-v2-unsigned.ipa ZYNPJ-Jihe-vx.y.z-unsigned.ipa
copy ...ipa ...tipa
python check-x.y.z.py ZYNPJ-Jihe-vx.y.z-unsigned.ipa
```

`check` 脚本模板直接抄上一版，至少覆盖：版本号 / Build、**每个 `.appex` 与 `.framework` 的 `CFBundleExecutable` + `CFBundlePackageType`**、主二进制 0755、本版新增符号。全 PASS 才发。

## 4. 发布

```powershell
gh release create vx.y.z --target <构建所用 commit 的 40 位 SHA> `
  --title "vx.y.z · <标题>" --notes-file RELEASE_NOTES_x.y.z.md `
  ZYNPJ-Jihe-vx.y.z-unsigned.ipa ZYNPJ-Jihe-vx.y.z-unsigned.tipa `
  RELEASE_NOTES_x.y.z.md check-x.y.z.py
gh release edit vx.y.z --latest
gh api repos/85162262/ZYNPJ-Jihe-Zhixing/releases/latest --jq '.tag_name'
```

- `.ipa` 和 `.tipa` 是同一个包的两个后缀，都传，用户各取所需。
- `--target` 用产出该 IPA 的那次构建的 commit；之后只改文档的提交不影响。

## 5. 核对软件源（自动化，但要眼看一遍）

Release 事件会触发 `Update AltStore source`，正常 15 秒内完成：

```powershell
gh run list --workflow update-altstore-source.yml --limit 2
$j = (Invoke-WebRequest -UseBasicParsing 'https://raw.githubusercontent.com/85162262/ZYNPJ-Jihe-Zhixing/main/altstore-source.json').Content | ConvertFrom-Json
$j.apps[0].versions | Select-Object version,size,downloadURL
```

首条必须是新版本，`size` 与本地产物字节数一致。如果 workflow 失败，看 `--log-failed`；修完用 `gh workflow run update-altstore-source.yml --ref main` 手动补一次。

> 2.1.41 那次的教训：`actions/checkout` 在 release 事件下是 detached HEAD，`git push` 会以 128 失败。现在已固定 `ref: main`。

## 6. 收尾

- README「版本与下载」表：当前版本、Release 链接、IPA 名、字节数、SHA-256。
- README「更新日志」加一条：根因 → 改了什么 → run id / 字节数 / check 结果。
- 上传 CDN 给不方便翻 GitHub 的用户（`.tipa` / `.ipa` / 说明文件各一份）。
