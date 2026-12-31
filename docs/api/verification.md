# 静的検証 API

トポロジデータを静的に検証する API。全レイヤ、または 1 つのレイヤを、そのネットワークタイプに応じて検証する。

* GET `/topologies/<network>/<snapshot>/topology/verify` : 全レイヤを検証
* GET `/topologies/<network>/<snapshot>/topology/<layer>/verify` : 1 つのレイヤを検証
* オプション
  * `severity`: [任意] 基準とする severity (デフォルト: debug)

```shell
curl -s http://localhost:9292/topologies/mddo-ospf/original_asis/topology/layer1/verify
```

# YANG スキーマ検証 API

保存済みのトポロジデータ(netomox で読み込む前の JSON)を、[topolint](https://github.com/ool-mddo/topolint) の YANG スキーマで検証する。

* GET `/topologies/<network>/<snapshot>/topology/verify_schema`
* オプション
  * `layer`: [任意] 検証する network 名 (省略時は全体)

```shell
curl -s http://localhost:9292/topologies/mddo-ospf/original_asis/topology/verify_schema
```

応答は `{"checkup": "yang schema check", "messages": [{"severity", "path", "message"}]}`。違反があっても status は 200。
ファイルや network がない場合は 404、検証できない (yanglint がないなど) 場合は 503。

## 保存時の自動チェック

`POST /topologies/<network>/<snapshot>/topology` は、保存の直前に同じ検証をする。環境変数 `NETOMOX_EXP_SCHEMA_CHECK` で動作を切り替える (未設定と不正な値は `warn`)。

| 状況 | `off` | `warn` | `strict` |
|---|---|---|---|
| 違反なし | 保存 | 保存 | 保存 |
| 違反あり | 保存 | 保存し、ログに出す | 保存せず 422 (本文は検証結果) |
| 検証できない | 保存 | 保存し、ログに出す | 保存せず 503 |

ログ (`[schema-check]`) には件数と先頭 10 件を出す。全件は `verify_schema` で確認する。

`strict` は、呼び出し元 (model-conductor) が保存の失敗を扱わないため、まだ使わない。拒否すると、呼び出し元には成功に見えたまま、データが保存されない (上書きの場合は古いデータが残る)。

## topolint gem (公開するまで)

topolint は未公開のため、ローカルで作った gem を `local_gems/` (git 管理外) に展開して使う。

```shell
# topolint のリポジトリで
gem build topolint.gemspec
# netomox-exp で
gem unpack /path/to/topolint-0.1.1.gem --target local_gems
gem specification /path/to/topolint-0.1.1.gem --ruby > local_gems/topolint-0.1.1/topolint.gemspec
```

`yanglint` (Debian / Ubuntu の `libyang3-tools`) が必要。パスは `TOPOLINT_YANGLINT` で指定できる。
