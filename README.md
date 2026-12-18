# rime-ice-deb

为 Ubuntu 26.04 LTS 的 IBus Rime 打包固定版本的[雾凇拼音](https://github.com/iDvel/rime-ice)。系统级词库由 `.deb` 管理，个人配置、个人词库和 Rime 用户数据库保留在当前用户目录。

## 构建

构建环境需要 Bash、Git、Python 3、`dpkg-deb` 等 Debian 打包工具，以及访问上游仓库的网络。推荐使用 Ubuntu 26.04。

```bash
sudo apt update
sudo apt install git rsync dpkg-dev lintian python3
git clone https://github.com/Yeecean/rime-ice-deb.git
cd rime-ice-deb
bash scripts/build
ls -lh dist/*.deb
```

脚本按 `packaging/UPSTREAM_COMMIT` 获取固定上游提交，从干净的暂存目录生成软件包。`.deb` 文件名包含软件包版本，请以 `dist/` 中的实际文件为准。

## 安装与启用

在目标 Ubuntu 26.04 机器上安装实际生成的包，APT 会处理声明的依赖。

```bash
sudo apt install ./dist/my-ibus-rime-ice_1.0.0+20261214-1_all.deb
```

随后以当前桌面用户运行，不能加 `sudo`。

```bash
rime-ice-setup
```

在“设置 → 键盘 → 输入源”中添加 Rime，再选择雾凇拼音方案。若输入源或候选内容未刷新，可重新部署、重新选择输入源，或注销后重新登录。部署脚本不会强行重启桌面输入法进程。

## 个人词库与升级

个人词典位于 `~/.config/ibus/rime/my_words.dict.yaml`，在 `...` 后按“词语、拼音、权重”三列填写，列之间使用真正的 Tab。例如，以下词条的三列由两个 Tab 分隔：

```text
高性能计算	gao xing neng ji suan	100
稀疏矩阵	xi shu ju zhen	100
```

也可以用 `printf` 明确写入 Tab，避免编辑器自动转换为空格：

```bash
printf '%s\t%s\t%s\n' \
  '高性能计算' 'gao xing neng ji suan' '100' \
  '稀疏矩阵' 'xi shu ju zhen' '100' \
  >> ~/.config/ibus/rime/my_words.dict.yaml
```

修改后再次以普通用户运行 `rime-ice-setup`。

升级时安装新版 `.deb`，再以普通用户运行 `rime-ice-setup`。软件包不应覆盖 `default.custom.yaml`、个人词典或用户数据库。用户修改过 `default.yaml` 时，请按部署脚本的提示比较生成的新模板。

备份用户数据可使用以下命令。

```bash
tar -czf "$HOME/rime-user-backup.tar.gz" -C "$HOME/.config/ibus" rime
```

卸载仅移除系统软件包，个人目录由用户自行备份和处理。

```bash
sudo apt remove my-ibus-rime-ice
```

## 检查与 Actions

在临时 Ubuntu 26.04 容器内以 root 执行：

```bash
bash scripts/check
```

`scripts/check` 自身运行在已经启动的临时 Ubuntu 26.04 容器内，不负责自行启动容器。容器外负责准备隔离环境并调用它。脚本以 root 安装和卸载软件包，并在容器内以普通用户测试 Rime 部署。不要在宿主机直接执行其中的安装、卸载或部署命令，也不要用宿主机检查代替容器检查。

GitHub Actions 构建并运行检查后，可在对应工作流运行页面下载 `.deb` artifact。artifact 是工作流产物，不代表已经过人工桌面输入测试。

## 更新固定上游

1. 审查雾凇拼音的新提交、运行时清单、Lua/OpenCC 资源及安装说明。
2. 将确认的完整提交 SHA 写入 `packaging/UPSTREAM_COMMIT`，同时提高 `packaging/control` 中的软件包版本。
3. 重新运行 `bash scripts/build` 和 `bash scripts/check`，审查包元数据、文件清单、依赖和冲突。
4. 在目标测试机验证安装、中文输入、升级、个人数据保留及卸载。

不要直接跟踪上游 `main` 构建正式包，也不要让 Plum 和本软件包共同更新同一批系统文件。

## 许可

上游雾凇拼音资源遵循其 `LICENSE`，软件包内保留相应版权信息。
