# 首次实现与验证记录

## 验证环境

- 拉取 `docker.io/library/ubuntu:26.04` 成功。
- 在一次性 rootless Podman 容器 `rime-ice-test` 中准备 Ubuntu 依赖，仅复制项目文件。
- 未在宿主机安装软件包、修改输入法、网络或系统配置。

## 实际执行结果

- `bash tests/setup.sh`：通过，11/11 项；覆盖首次部署、重复部署、配置升级、用户修改保护、符号链接拒绝、部署失败返回码及缺少共享数据。
- 容器内 `bash scripts/check`：通过，输出 `All checks passed`。
- 构建从 `packaging/UPSTREAM_COMMIT` 固定的 `a324536f15d62f0f46315c4ee93f58d01d294342` 获取上游内容，生成 `my-ibus-rime-ice_1.0.0+20261214-1_all.deb`。
- Lintian：无 error；保留两个 warning：`copyright-without-copyright-notice`、`initial-upload-closes-no-bugs`。
- 集成测试检查了 `.deb` 元数据、依赖、文件清单、文件所有权冲突、`my_words` 导入及用户数据隔离。
- 在容器内以 root 安装软件包，再切换为普通用户运行真实 `rime_deployer` 部署，生成 `rime_ice.prism.bin` 和 `rime_ice.table.bin`。
- 升级到 `1.0.0+20261214-1+ciupgrade1` 后重新部署，个人词典、`default.custom.yaml` 和用户数据库哨兵均保持不变。
- 卸载软件包后，系统文件移除，个人词典、自定义配置和用户数据库哨兵仍保留。
- 首轮产物 SHA-256：`72cca452953a332878c9a4621cfa7f564dca8a9da2c52c060224f9ea67c7ee55`。该值对应改用 `git archive` 获取固定上游之前的首轮构建产物，不适用于后续构建。

## 未验证

- NOT-TESTED：真实 Ubuntu 26.04 桌面 IBus 会话中的输入法添加、GUI 候选显示、中文输入、Lua/OpenCC 实际交互及注销重启后的刷新行为。容器内只验证了真实部署工具和生成产物，不能等同于桌面输入测试。
