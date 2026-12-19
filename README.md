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
sudo apt install ./dist/my-ibus-rime-ice_1.0.0+20261214-3_all.deb
```

随后以当前桌面用户运行，不能加 `sudo`。

```bash
rime-ice-setup
```

在“设置 → 键盘 → 输入源”中添加 Rime，再选择雾凇拼音方案。若输入源或候选内容未刷新，可重新部署、重新选择输入源，或注销后重新登录。部署脚本不会强行重启桌面输入法进程。

## 本地词频学习

雾凇主拼音方案默认启用 Rime 用户词典。选中并确认候选后，Rime 会根据使用记录调整排序。例如，多次从 `shijie` 选择“视界”，它的排名可能会上升。具体顺序还受原始词频和其他候选影响。无需手动改权重或反复部署。

学习记录保存在 `~/.config/ibus/rime/rime_ice.userdb/`，部署脚本不会清空它。若要关闭，在个人 `rime_ice.custom.yaml` 的 `patch:` 下加入 `"translator/enable_user_dict": false` 并重新部署。

部署会检查编译产物，在用户目录缺少 `lua/lunar.db` 时链接到系统农历库，并在桌面会话中报告 IBus 引擎。引擎显示 Rime 时，可输入 `N20240210` 验证农历候选“甲辰龙年正月初一”。

## 精选词表

软件包 `1.0.0+20261214-2` 起附带两份静态离线精选词表，用来补充较新的日常词和技术词：

- `lexicons/daily.tsv`：日常新词，取自 gaboolic/rime-frost 并补充自编词条。
- `lexicons/tech.tsv`：原创词条，覆盖 AI、开发、Linux 等主题。

两份词表的来源与许可记录在 `lexicons/SOURCES.md`，软件包内同样安装一份 `SOURCES.md`。

词表格式为 UTF-8、无 BOM、无表头、LF 换行，每行三列，用真正的 Tab 分隔：中文词条、无声调小写且以单个空格分隔的拼音、20~100 的正整数权重。

```text
向量数据库	xiang liang shu ju ku	90
智能体编排	zhi neng ti bian pai	80
```

以上两行取自 `lexicons/tech.tsv`，只用于说明格式；实际候选与顺序以部署后的输入结果为准。

构建时 `scripts/build` 调用 `scripts/compile-lexicons.py`，把两份词表编译为 `cn_dicts/yeecean_daily.dict.yaml` 和 `cn_dicts/yeecean_tech.dict.yaml`。编译会对照 `upstream/rime-ice/cn_dicts/{8105,base,ext,tencent,others}.dict.yaml` 以及主词典 `upstream/rime-ice/rime_ice.dict.yaml` 去重，雾凇已收录的词面不再写入。编译后的词典随包安装到 `/usr/share/rime-data/cn_dicts/`，版本号与软件包版本一致。

主词典的 `import_tables` 顺序为 `my_words` 在前，`cn_dicts/yeecean_daily` 和 `cn_dicts/yeecean_tech` 在后，个人词典优先于两份精选词表。词表在构建阶段离线编译，安装和使用过程不联网。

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

升级到 `1.0.0+20261214-3` 时安装新版 `.deb`，再以普通用户运行 `rime-ice-setup` 重新部署：

```bash
sudo apt install ./dist/my-ibus-rime-ice_1.0.0+20261214-3_all.deb
rime-ice-setup
```

重新部署后，新增词表才会随主词典一起重建缓存。软件包不应覆盖 `default.custom.yaml`、个人词典或用户数据库。用户修改过 `default.yaml` 时，请按部署脚本的提示比较生成的新模板。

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
