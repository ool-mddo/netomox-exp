# CLAUDE.md — netomox-exp

## プロジェクト概要

netomox-exp は、ネットワークトポロジデータ（RFC8345形式）を管理・操作する Ruby 製 REST API サーバーです。
ool-mddo プロジェクトのバックエンドとして機能し、Batfish による設定解析結果（CSV）から
ContainerLab / cRPD ベースのエミュレーション環境構築までをつなぐパイプラインを担います。

## 重要な前提・制約

- **Rubyバージョン:** 3.4 以上
- **`topolint` gem:** GitHub Packages (`ool-mddo` org) から取得し、版を固定する。実行には `yanglint` (`libyang3-tools`) も必要 ([docs/api/verification.md](docs/api/verification.md))。スキーマ検証と `GET .../topology` の XML 応答 ([docs/api/topology_data.md](docs/api/topology_data.md)) で使う
- **`netomox` gem:** GitHub Packages (`ool-mddo` org) からのみ取得可能。`bundle install` に GitHub 認証が必要
- **ポート番号:** 9292 に hardcode あり（[lib/api/helpers_usecase.rb](lib/api/helpers_usecase.rb) L50, L64）
  - `external_as_topology` / `iperf_commands` API が自身に HTTP リクエストを送る self-call 設計
- **URL マッチ順序:** `/layer_type_:layer_type`、`/verify`、`/verify_schema` は `/:layer` より先にマウントする必要がある
  （[lib/api/topologies/network/snapshot/topology.rb](lib/api/topologies/network/snapshot/topology.rb) L73-74 参照）
- **`ns_convert_table.json` の事前初期化:** `converted_topology`, `batfish_layer1_topology`,
  `containerlab_topology`, `nodes`, `interfaces`, `config_params` の各 API はスナップショット
  ディレクトリ内の `ns_convert_table.json` が存在することを前提とする。存在しない場合は 404 エラー。
  ファイルは `POST /topologies/:nw/:ss/ns_convert_table` で生成される。
- **`DELETE /topologies/:nw/:ss` はスナップショットディレクトリごと削除:** `FileUtils.rm_rf` で即時削除。
  `conduit_topology` API が既存の `*_conduitN` スナップショットを削除する際に使用される。
  失敗しても後続処理は続行 (デバッグのため残す設計)。
- **`eval` 使用:** CSV の配列フィールドのパース時に `eval` を使用している
  ([lib/topology_builder/csv_mapper/table_base.rb](lib/topology_builder/csv_mapper/table_base.rb) の `parse_array_string`)
- **JSON gem:** v3.x を使用。`JSON.parse` / `JSON.dump` はオプションなしで呼び出しており互換性に問題なし
- **CSV gem:** Ruby 3.4 以降は明示的に Gemfile へ記載が必要（`require 'csv'` は lib 内で使用中）

## 環境変数

| 変数 | デフォルト | 説明 |
|------|------------|------|
| `MDDO_QUERIES_DIR` | `./queries` | Batfish CSV（入力）のルートディレクトリ |
| `MDDO_TOPOLOGIES_DIR` | `./topologies` | トポロジ JSON / NS 変換テーブルの保存先 |
| `MDDO_USECASES_DIR` | `/mddo/usecases` | ユースケース YAML / CSV のルートディレクトリ |
| `MDDO_PROFILES_DIR` | `profiles` | netoviz2 のダイアグラムプロファイル (人が書く YAML) のルートディレクトリ (`<network>/<名前>.yaml`)。読み取りのみ |
| `NETOMOX_EXP_LOG_LEVEL` | `info` | ログレベル（fatal / error / warn / info / debug） |
| `NETOMOX_LOG_LEVEL` | `info` | netomox gem のログレベル |
| `NETOMOX_EXP_SCHEMA_CHECK` | `warn` | topology 保存時の YANG スキーマ検証 (`off` / `warn` / `strict`。[docs/api/verification.md](docs/api/verification.md)) |

## 開発コマンド

```bash
# 依存インストール（GitHub Packages 認証が必要）
export BUNDLE_RUBYGEMS__PKG__GITHUB__COM="USERNAME:TOKEN"
bundle install

# 開発サーバー起動（ファイル変更で自動リロード）
rerun bundle exec rackup -s webrick -o 0.0.0.0 -p 9292

# コンテナ内（volume マウント）の場合
rerun --force-polling bundle exec rackup -s webrick -o 0.0.0.0 -p 9292

# lint
bundle exec rake rubocop
bundle exec rubocop --autocorrect   # safe fixes only
bundle exec rubocop -A               # unsafe fixes も含む

# API ドキュメント生成 (YARD)
bundle exec rake yard
bundle exec yard server   # http://localhost:8808/

# Docker イメージビルド（認証が必要）
ghp_credential="USERNAME:TOKEN" docker buildx build -t netomox-exp --secret id=ghp_credential .
```

## テスト

RSpec (`spec/`)。計画・方針は [docs/test_plan.md](docs/test_plan.md) を参照。

```bash
# テスト用 gem (rspec, rack-test) は Gemfile の optional group `test`。
# 本番イメージには入らない (Dockerfile は group 指定なしで bundle install)。
export BUNDLE_WITH=test
bundle install
bundle exec rspec          # または bundle exec rake spec
UPDATE_GOLDEN=1 bundle exec rspec   # golden (spec/fixtures/golden) の再生成。差分は必ずレビューすること
```

- `spec/fixtures/` は `queries/` `topologies/` `usecases/` (mddo-fw) のコピーで固定されたデータ (自動生成物を直接参照しない)。
  `queries/mddo-fw-fhrp` (VRRP/HSRP) と `queries/mddo-fw-endpoint` (endpoint ノード: HOST と `*svrN`) は専用の派生 fixture。
- `MDDO_*_DIR` は `spec/spec_helper.rb` が一時ディレクトリに向ける (app を require する前に設定される)。
- CI: `.github/workflows/test.yaml` (rubocop + rspec)。push 時は `actions.yaml` から呼ばれ、成功した場合のみ image を build/push する。`.dockerignore` で `spec` 等はイメージから除外。
- `lib/test_*.rb` は手動実行スクリプト (assert なし。イメージには含めない)。

## ディレクトリ構成の要点

```
lib/api/               # Grape REST API 定義（ルーティング層）
lib/topology_builder/  # Batfish CSV → RFC8345 JSON 変換
lib/convert_namespace/ # オリジナル ↔ エミュレーション名前空間変換
lib/convert_topology/  # RFC8345 → Batfish / ContainerLab 形式変換
lib/static_verifier/   # レイヤー別静的検証（L1/L2/L3/OSPF/BGP）
lib/usecase_deliverer/ # ユースケース固有データ生成（外部AS、iperf）
model_defs/            # プロトタイプ用手書きトポロジ定義（本番フローとは独立）
```

詳細は [docs/architecture.md](docs/architecture.md) を参照。

## FHRP (VRRP/HSRP) TP アトリビュート JSON スキーマ

layer3 TP の `fhrp` アトリビュート (`vrrp_props.csv` / `hsrp_props.csv` → topology.json) の canonical definition:
**`playground/docs/fhrp_termination_point_attributes.md`**
(`vrrp_props.csv` / `hsrp_props.csv` は無くても空として扱う。netomox 0.14.0 以降が必要)

## FW ノードアトリビュート JSON スキーマ

FW アトリビュートの JSON スキーマは複数リポジトリをまたがる canonical definition として管理されている:
**`playground/docs/firewall_node_attributes.md`**

このファイルには以下が記載されている:
- per-node JSON / topology endpoint payload / topology.json 内の配置の各スキーマ
- l3 ノードアトリビュートの `flag: ["firewall"]` と `firewall` アトリビュートの二重構造の説明
- netomox gem の `ATTR_DEFS[ext:]` との整合性制約

## netoviz2 向け API (`/topologies/:network/:snapshot/netoviz2/*`, `/topologies/:network/netoviz2/profiles`)

netoviz2 (汎用トポロジビューワー) が必要とする構造を、`topology.json` から整形して返す読み取り専用 API。
**canonical definition (データ形式・API 仕様): `playground/docs/netoviz2_data_format.md`**。

| API | 内容 |
|---|---|
| `GET .../summary` | レイヤ一覧 (kind、支持関係、rank、件数)、`flags`、`has_diff`、`warnings`、`etag` |
| `GET .../layers/:layer` | 当該レイヤの構造 (nodes / tps / links。属性なし) |
| `GET .../supports` | 全レイヤのオブジェクト間 support |
| `POST .../attributes` | 指定 ID の属性・diff の詳細 (読み取りのみの POST。最大 200 件) |
| `GET /topologies/:network/netoviz2/profiles` | network のダイアグラムプロファイル (schematic レイアウト用)。`$MDDO_PROFILES_DIR/<network>/*.{yaml,yml}` を **JSON に変換して**返す (snapshot には依存しない) |

* 実装: ロジックは `lib/netoviz2/` (`ObjectId`、`Model`、`LayerGraph`、各 `*Builder`、`ModelCache`)、API は `lib/api/topologies/network/snapshot/netoviz2_api.rb` と `lib/api/helpers_netoviz2.rb`。
* **整形処理は netomox gem のオブジェクトモデルを使う** (生の Hash を直接操作しない)。`attributes` は gem が保持する属性 (`attribute.to_data`) をそのまま返す。gem が保持しないキー (node 直下の未宣言のキーなど) は表示されない (必要なら gem 側に追加する)。
* オブジェクトの ID: 各セグメントをパーセントエンコードして `/` で連結 (node `<nw>/<node>`、tp `<nw>/<node>/<tp>`、link `<nw>/~link/<link-id>`)。ID の先頭セグメントは layer の ID。
* diff: `_diff_state_` から状態を導出し、`added` / `deleted` / `changed` のときだけ `diff` を付ける。`_diff_state_` は diff でないトポロジにも `kept` で入っている (netomox が常に出力する) ため、存在では判定しない。
* ETag (`v<スキーマ版>-<mtime>-<size>`): GET は `If-None-Match` に一致すると 304。モデルは ETag をキーに直近 2 件をキャッシュする (想定上限 (30,000 TP) では 1 リクエスト約 2.8 秒のため)。
* 属性・support 内の差分 (`_diff_state_` の `pair: attribute` / `support` と `diff_data`) の復元には netomox 0.15.1 以降が必要 (`AttributeBase` が `_diff_state_` を復元する)。0.15.0 以前の gem では、属性内の差分は得られず、関連するテストは pending になる。
* **プロファイル API (`profiles`)** (仕様: `playground/docs/netoviz2_data_format.md` 4.5):
  * 実装は `lib/netoviz2/profile_files.rb` (`ProfileFiles`) と `lib/api/topologies/network/netoviz2_profiles_api.rb`。`Network` に、`Snapshot` より**先に** mount する (`netoviz2` を snapshot 名として扱わないため)。
  * 変換するだけで、プロファイルの意味は検証しない (検証・選択は netoviz2)。応答は `{network, profiles: [{name, etag, documents, error?}]}`。YAML の文書 (`---` 区切り) ごとに `documents` の 1 要素。
  * **ファイル単位のエラー:** 構文エラー、JSON で表せない書き方 (アンカー・エイリアス・タグ、文字列でないキー、日付・シンボル、`.nan` / `.inf`、深さ 64 超)、1MB 超のファイルは、そのファイルだけ `error` にする (HTTP は 200。他のファイルは返す)。安全な読み込みだけを使う (`Psych.safe_load`。`Psych.parse_stream` の各文書を、再 emit して `safe_load(aliases: false)` する。`to_ruby` は制限が無いので使わない)。
  * 名前は `[A-Za-z0-9_][A-Za-z0-9_.-]*` (ファイル名から拡張子を除く) だけ。通常のファイルだけを読み、シンボリックリンクは辿らない (network ディレクトリも)。network 名が `..`・`/` を含む、などのときは `[]`。`a.yaml` と `a.yml` があれば `a.yaml`。
  * ETag ヘッダ・304・`schema_version` は持たない (毎回ファイルを読む)。型は YAML 1.1 (Psych) の規則 (`017` は 15、`yes` は真偽値)。
* 参照解決は gem の `find_*` ではなく、ID の索引で行う (`__` を含む名前でも正しく動き、線形探索を避けるため)。

## 名前空間変換: FW ノード (vSRX) 対応

`lib/convert_namespace/namespace_convert_table/` の変換テーブルは、
layer3 ノードが FW ノード（vSRX）かどうかで変換ルールを分けている。

**FW ノード判定 (`firewall_node?` in `convert_table_base.rb`):**  
`mddo-topology:l3-node-attributes` の `flag` に `"firewall"` を持つノードを FW ノードと判定する。
この `flag` は netomox gem が属性として保持するので、変換前・後のどちらの出力にも残る。
`ConvertTable#load_from_topology` が生の topology JSON から FW ノード名 Set を抽出し (`extract_l3_firewall_node_names`)、
全サブテーブルに注入 (`firewall_node_names=`)。`node.attribute.firewall` は全ノードで常に non-nil のため使用不可。

**networks アトリビュートの引き継ぎ:**  
`ietf-network:networks` 直下の `mddo-topology:networks-attributes` (conduit の生成元 blueprint の flag) は、
`NamespaceConverterBase#copy_networks_attribute` が変換後の `PNetworks` にコピーする
(`NamespaceConverter#convert` / `UpperLayer3Filter#filter`)。スキーマ: [docs/networks_attributes.md](../../docs/networks_attributes.md)

**TP 名変換ルール:**

| | cRPD ノード | vSRX（FW）ノード |
|---|---|---|
| `l3_model` | `ethN.0`（連番） | 元の JunOS インタフェース名（例: `ge-0/0/1.0`） |
| `l1_agent` | `ethN`（連番） | 元の物理名（例: `ge-0/0/1`、ユニット番号なし） |
| `l1_principal` | `ethN`（連番） | Proxmox ホスト側 NIC 名（例: `eth3`） |

**vSRX の `l1_principal` 割り当て順序:**
- `management` インタフェース → `eth1`
- `control` インタフェース → `eth2`
- `fabric` インタフェース (ge-0/0/0 / ge-7/0/0) → `eth3` (固定; L3 TP に現れないが containerlab で直接使用)
- データポート → `ge-x/y/z` を若番ソートして `eth4` 以降を割当て。ただし HA パートナー側の FPC 番号
  (下記) に属するポートは、自ノードのポートとは**別グループとして独立に** `eth4` から番号を振り直す
- 同一物理ポートの複数サブインタフェースは同じ `ethM` を共有

**HA ペアの config 共有に関する注意:** chassis cluster 構成では fw-1/fw-2 (node0/node1) が
同一の設定内容を持つため、両ノードの L3 TP に自分側 (`ge-0/*/*`) とパートナー側 (`ge-7/*/*`) の
データポートが両方現れる（実リンクは自分側にしか無い、いわば「幽霊」ポート）。しかし
`NamespaceConverter#rewrite_node` はノードの全 TP（実リンクの有無を問わず）を変換テーブルで
引くため、パートナー側ポートも変換テーブルへのエントリ自体は必要。
`build_firewall_eth_map` は `partner_fpc_number(node)` (`pair` の相手側の fabric メンバー
インタフェースから判定) でパートナー側の FPC 番号を求め、そのポート群だけを自分側とは別グループに
分けて `eth4` から番号を振り直す（`assign_sequential_eth_names`）。結果として自分側とパートナー側で
同じ `ethM` が重複して使われるが、パートナー側ポートは実体のない参照専用エントリのため実害はない。

**静的ルートの next-hop インタフェース (`StaticRouteTpTable`):**
- cRPD ノード: `'dynamic'` に変換
- vSRX（FW）ノード: 元の JunOS インタフェース名を保持

## 追加済みエンドポイント・ヘルパー

### `DELETE /topologies/:network/:snapshot`

スナップショットディレクトリを削除する。`FileUtils.rm_rf` で即時削除。
`topology.json` と `ns_convert_table.json` の両方が同じディレクトリにあるため、同時に削除される。
`lib/api/topologies/network/snapshot.rb` に定義。

### `GET /usecases/:usecase/:network/:snapshot/topology`

usecase ディレクトリ内の blueprint topology JSON を返す。
`$MDDO_USECASES_DIR/:uc/:nw/:ss/topology.json` を読み込む。
`lib/api/usecases/usecase/network/snapshot/blueprint_topology.rb` に定義。

呼び出し例:
```
GET /usecases/refocus_topology/mddo-fw/original_asis_blueprint/topology
→ usecases/refocus_topology/mddo-fw/original_asis_blueprint/topology.json
```

### `Helpers#read_usecase_snapshot_topology(usecase, network, snapshot)`

`helpers_usecase.rb` に追加したヘルパーメソッド。
`USECASE_DIR/:uc/:nw/:ss/topology.json` を `read_json_file` で読んで返す。
`blueprint_topology.rb` のルートブロックから呼び出される。
(`USECASE_DIR` 定数は `Helpers` モジュール内でしかアクセスできないため、ルートから直接参照不可。)

## ContainerLab トポロジ変換: FW ノード (proxmox) 対応

`GET /topologies/:nw/:ss/topology/:layer/containerlab_topology` で `usecase` パラメータを渡すと、
ユースケース params.yaml の `containerlab_nodes` セクションに定義されたノードごとの設定を優先的に使用する。

**`containerlab_nodes` (params.yaml):**
ノード名をキーとするハッシュ。各エントリが `ContainerLabConverter#find_clab_node_params` で参照される。
`l3_preallocated_resources` とは独立した別セクション（処理コードは共有しない）。

サポートするフィールド: `kind`, `image`, `env`, `binds`, `ports`, `labels`
（`startup-config` は付与されない — proxmox/VM ベースのノードは config ファイル注入を使わない）

```yaml
# usecases/<usecase>/<network>/params.yaml
containerlab_nodes:
  site-a-fw-1:
    kind: linux
    image: 'rtedpro/proxmox:9.2.3'
    env:
      container: docker
    binds:
      - /dev/kvm:/dev/kvm
      - /tmp/proxmox-shared:/var/tmp
      - /tmp/proxmox-shared/qemu:/opt/qemu-shared
    ports:
      - "8006:8006"
    labels:
      ansible-group: junos
      clusterid: 1
      redundant: act   # secondary は "sby"
```

**優先順位 (`select_node_data` の参照順):**
1. `containerlab_nodes` に定義あり → その定義を使用（FW / proxmox ノード）
2. `l3_preallocated_resources` の `emulated_params` に定義あり → そちらを使用（Nokia SR-SIM 等）
3. いずれも未定義 → `juniper_crpd` デフォルト（cRPD ノード）

実装: [`lib/convert_topology/containerlab_converter.rb`](lib/convert_topology/containerlab_converter.rb)

### endpoint ノード

- 判定 (`L3DataBuilder#endpoint_node?`): L3 ノード名が `*svrN` に一致、または `node_props.csv` の
  `Configuration_Format` が `HOST` (Batfish host JSON 由来) のとき `node_type: endpoint`。
- `ContainerLabConverter#make_node_data` は endpoint を `kind: linux` + `exec` で出力する
  (`endpoint_exec_commands`: TP の `ip addr add` / `ip link set ... mtu 1500` (固定) と static route の `ip route`)。
  default route (`0.0.0.0/0`) は `ip route del default` してから `ip route add default via` する。
  コマンドが空のとき `exec` は出力されない (`define_node_data` が空値を除外)。

### FW HA ペアの fabric リンク自動生成

`ContainerLabConverter#convert` は通常の L3 リンクに加え、FW HA クラスタのファブリックリンクを自動追加する。
ファブリックリンクは L3 トポロジに現れないが、エミュレーション環境では必要なリンク。

**eth 番号の割り当て (vSRX / Proxmox):**
| eth 番号 | 用途 |
|---|---|
| eth1 | management |
| eth2 | control (JunOS eth0 相当) |
| eth3 | **fabric** (ge-0/0/0 / ge-7/0/0 — 固定) |
| eth4 以降 | データポート (ge-x/y/z を若番ソート。HA パートナー側ポートは別グループとして
  独立に eth4 から採番されるため、自分側と番号が重複しうる — 詳細は上記「名前空間変換」節参照) |

primary ノードの `node.attribute.firewall.pair` から secondary ノードを特定し、
primary:eth2 ↔ secondary:eth2 (control) と primary:eth3 ↔ secondary:eth3 (fabric) の 2 本のリンクを生成する。
secondary ノードがトポロジ内に見つからない場合はリンクを追加しない。

環境名 (`name:`) は `env_name` パラメータ省略時は snapshot 名になる (指定時はその値で上書き)。

**関連メソッド:**
- `firewall_primary_node?(node)` — primary/secondary 判定
- `FIREWALL_PAIR_LINK_ETHS` — `%w[eth2 eth3]`（固定）
- `make_pair_links(primary_node)` — 1 ペア分のリンク Hash 配列を生成（相手ノード不在なら空）
- `firewall_pair_link_data` — 全 HA ペアの直結リンク Array を返す

### ns_convert_table の fabric インタフェースエントリ

`TermPointNameTable#make_table_for_firewall_actual` は、L3 TP として現れない fabric インタフェース
(ge-0/0/0 / ge-7/0/0) のエントリも変換テーブルに追加する。

```json
"site-a-fw-1": {
  "ge-0/0/1.0": { "l3_model": "ge-0/0/1.0", "l1_agent": "ge-0/0/1", "l1_principal": "eth4" },
  "ge-0/0/0":   { "l3_model": "ge-0/0/0",   "l1_agent": "ge-0/0/0", "l1_principal": "eth3" }
}
```

fabric インタフェースはサブインタフェース指定なし (物理ポート直接使用のため `.0` サフィックスなし)。
`extract_fabric_member_interfaces(node)` が `pair[...]['atypical_interfaces']` から取得する。

## ns_convert_table のスナップショット単位管理

変換テーブルはスナップショットごとに独立して管理される:

- **ファイルパス:** `$MDDO_TOPOLOGIES_DIR/<network>/<snapshot>/ns_convert_table.json`
  (topology.json と同一ディレクトリ)
- **REST API:** `GET/POST/DELETE /topologies/:nw/:ss/ns_convert_table`
  (`lib/api/topologies/network/snapshot/ns_convert_table.rb`)
- **自動削除:** `DELETE /topologies/:nw/:ss` で snapshot ディレクトリを `rm_rf` すると自動削除される
- **404:** `ns_convert_table.json` が存在しない状態で参照 API を呼ぶと 404 を返す

### POST の動作

| リクエストボディ | 動作 |
|---|---|
| `{ usecase: "..." }` または空 | URL の `:ss` の `topology.json` からテーブルを生成・保存 |
| `{ convert_table: {...} }` | 提供されたテーブルを直接保存 (手動上書き) |

### original / emulated のペア保存

テーブルは origin (original) トポロジから生成した 1 枚で、方向別の内容は持たない。
model-conductor の `ns_convert` API が、同一内容を `original_*` と対応する `emulated_*` の両 snapshot に
`convert_table` として POST して保存する。保存後の同期は行わない (片方だけ DELETE しても他方は残る)。

ヘルパーメソッド: `ns_convert_table_file(network, snapshot)`, `read_ns_convert_table(network, snapshot)`,
`save_ns_convert_table(network, snapshot, data)`, `ns_converter_wo_topology(network, snapshot)`
