# 词库来源说明

## tech.tsv

`tech.tsv` 为本仓库原创词条，由代理围绕大模型、算力、集群、网络与工程工具等主题自编，未直接复制任何第三方词库。权重为人工估计，用于候选排序，不代表真实词频。

## daily.tsv

格式与 `tech.tsv` 一致：UTF-8、无表头、LF 换行，每行 `词条<Tab>无声调小写空格拼音<Tab>权重`，权重范围 20 到 100。

来源为 gaboolic/rime-frost 仓库的 `cn_dicts/others.dict.yaml`，许可证 GPL-3.0。永久链接如下：

https://github.com/gaboolic/rime-frost/blob/f0f40f031ab9d1d3feff8c6dedfe9de6e1168098/cn_dicts/others.dict.yaml

筛选与修改过程：

1. 从该快照中筛选生活、饮食、出行、社交、消费、娱乐等主题的候选词，并按同一主题自编补充了一批常用搭配。
2. 以 `upstream/rime-ice/cn_dicts/` 下的 `8105`、`base`、`ext`、`tencent`、`others` 五个词典为对照，剔除已在雾凇拼音出现的词条。
3. 与 `tech.tsv` 去重。
4. 另按项目筛选名单，从该快照按词面取拼音追加了一批词条，权重统一为 50。
5. 拼音按无声调小写、音节间以空格分隔书写。除统一为 50 的条目外，其余权重为人工估计，较常用的长词给较高值，所有取值都在 20 到 100 之间。
