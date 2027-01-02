# Architecture Overview — netomox-exp

## システム概要

netomox-exp は ool-mddo プロジェクトのネットワーク運用自動化パイプラインにおけるバックエンド API サーバーです。
以下の役割を担います。

1. **トポロジデータ管理** — RFC8345 形式の JSON を受け取り、ファイルシステムに保存・提供する
2. **トポロジ生成** — Batfish のクエリ結果（CSV）からマルチレイヤートポロジ（L1〜BGP-AS）を自動生成する
3. **名前空間変換** — 実機ネットワーク名称からエミュレーション環境名称への変換テーブルを管理・適用する
4. **形式変換** — RFC8345 トポロジを Batfish (layer1_topology.json) や ContainerLab (clab-topo.yaml) の入力形式に変換する
5. **静的検証** — 各レイヤーのトポロジ整合性を検証し、問題点をレポートする
6. **ユースケース支援** — pni_te（BGP トラフィックエンジニアリング）等のユースケース固有データを生成する

## パイプライン全体像

```
実機ネットワーク設定
    │
    ▼
Batfish（設定解析）
    │ CSV クエリ結果
    ▼
MDDO_QUERIES_DIR/<network>/<snapshot>/
    │  *.csv (edges_layer1, interface_props, ip_owners, routes, vrrp_props, hsrp_props, ospf_*, bgp_*, ...)
    │
    ▼  POST /topologies/:network/:snapshot/topology
netomox-exp
    │  TopologyBuilder (L1 → L2 → L3 → OSPF → BGP)
    ▼
MDDO_TOPOLOGIES_DIR/<network>/<snapshot>/topology.json
    │
    ├─ GET /topologies/:network/:snapshot/topology          → トポロジ取得 (Accept ヘッダで XML も可)
    │
    ├─ POST /topologies/:network/:snapshot/ns_convert_table  → 名前空間変換テーブル生成
    │       └─ <snapshot>/ns_convert_table.json
    │
    ├─ GET /topologies/:network/:snapshot/topology/:layer/batfish_layer1_topology
    │       └─ Batfish 再解析（エミュレーション環境設定検証）
    │
    └─ GET /topologies/:network/:snapshot/topology/:layer/containerlab_topology
            └─ ContainerLab（エミュレーション環境構築）
```

## コンポーネント構成

```
app.rb / config.ru
└── NetomoxExp::NetomoxRestApi (Grape::API)
    ├── ApiRoute::Topologies (/topologies)
    │   ├── GET/POST /topologies/index
    │   └── ApiRoute::Network (/:network)
    │       ├── DELETE /:network
    │       ├── GET /:network/snapshots
    │       ├── ApiRoute::Netoviz2ProfilesApi (/:network/netoviz2)  ※Snapshot より先に mount
    │       │   └── GET /profiles  ※ダイアグラムプロファイル (YAML → JSON。lib/netoviz2/profile_files.rb)
    │       └── ApiRoute::Snapshot (/:network/:snapshot)
    │           ├── ApiRoute::NsConvertTable (/:network/:snapshot/ns_convert_table)  ※POST/GET/DELETE
    │           ├── ApiRoute::Netoviz2Api (/:network/:snapshot/netoviz2)  ※netoviz2 向け (lib/netoviz2/)
    │           │   ├── GET  /summary
    │           │   ├── GET  /layers/:layer
    │           │   ├── GET  /supports
    │           │   └── POST /attributes
    │           └── ApiRoute::Topology (/:network/:snapshot/topology)
    │               ├── POST   (生成 or 登録)
    │               ├── GET    (取得)
    │               ├── GET upper_layer3 (L3+ フィルタ)
    │               ├── ApiRoute::LayerType (/layer_type_:type) ※先にマッチ
    │               ├── VerifyLayers          (/verify) ※/:layer より先にマッチ
    │               └── ApiRoute::Layer (/:layer)
    │                   ├── ConfigParams      (/config_params)
    │                   ├── ConvertLayerTopology (/batfish_layer1_topology, /containerlab_topology)
    │                   ├── LayerObjects      (/nodes, /interfaces)
    │                   └── VerifyLayer       (/verify)
    └── ApiRoute::Usecases (/usecases)
        └── ApiRoute::Usecase (/:usecase)
            └── ApiRoute::UsecaseNetwork (/:network)
                ├── UsecaseDataByFile  (GET /flows/:file, GET /params/*, GET :params)
                └── UsecaseSnapshot (/:snapshot)
                    └── UsecaseDataByTopology
                        ├── GET /external_as_topology
                        └── GET /iperf_commands
```

## ContainerLab 変換: endpoint ノード

`ContainerLabConverter` は `node_type: endpoint` のノードを `kind: linux` (image は `endpoint_image`) として出力し、
`exec` に次のコマンドを生成する (コマンドが空のときは `exec` キー自体を出力しない)。

- TP ごと: `ip addr add <ip> dev <l1_principal>`、`ip link set dev <l1_principal> mtu 1500` (MTU は固定)
- static route ごと: `0.0.0.0/0` は `ip route del default` + `ip route add default via <next-hop>`、
  それ以外は `ip route add <prefix> via <next-hop>`

## 名前空間変換の3層モデル

実機ネットワークとエミュレーション環境では、ノード名・インターフェース名の命名規則が異なります。
netomox-exp はこの変換を「ns_convert_table」として管理します。

```
original_node_name
    │
    ▼  NodeNameTable（変換テーブル）
    ├─ l3_model    : L3 トポロジモデル上の名前（エミュレーション環境）
    │                例: "regiona-rt1" → "regiona-rt1"（ノード名は変換なし）
    │                例: "Seg_192.168.0.0/30" → "Seg-192.168.0.0-30"（L3 セグメント）
    ├─ l1_agent    : エミュレーション環境の config 上の名前（cRPD/cEOS の設定ファイル名）
    │                例: セグメントノード → "Seg-192-168-0-0-30"（OVS bridge 設定名）
    └─ l1_principal: エミュレーション環境のインスタンス名（ContainerLab のノード名）
                     例: "regiona-rt1"、セグメントノード → OVS bridge インスタンス名
```

### インターフェース名変換: cRPD ノード vs vSRX（FW）ノード

`mddo-topology:l3-node-attributes` の `flag` に `"firewall"` を持つノードを FW ノードと判定し、
通常の cRPD ノードとは異なる変換ルールを適用します（`firewall_node?` in `convert_table_base.rb`）。
`node.attribute.firewall` は netomox gem の仕様上、全 L3 ノードで常に non-nil を返すため判定に使用不可。
`ConvertTable#load_from_topology` が生の topology JSON から FW ノード名を `Set` として抽出し、全サブテーブルに注入します。

| | cRPD ノード | vSRX（FW）ノード |
|---|---|---|
| 実体 | コンテナ（cRPD） | VM（Proxmox 上の vSRX） |
| `l3_model` | `ethN.0`（連番） | 元の JunOS インタフェース名（`ge-0/0/1.0`） |
| `l1_agent` | `ethN`（連番） | 元の物理名（`ge-0/0/1`、ユニット番号なし） |
| `l1_principal` | `ethN`（連番） | Proxmox ホスト NIC 名（`ethM`） |
| static route next-hop | `'dynamic'` | 元の JunOS インタフェース名 |

vSRX の `l1_principal` 割り当て:
- `management` → `eth1`、`control` → `eth2`
- `fabric` (ge-0/0/0 / ge-7/0/0) → `eth3`（固定。L3 TP には現れないが containerlab で直接使用）
- データポート: `ge-x/y/z` を若番ソートして `eth4` 以降（同一物理ポートのサブインタフェースは同じ `ethM`）
- chassis cluster の HA ペア (fw-1/fw-2) は config を共有するため、各ノードの L3 TP には自分側と
  パートナー側（実リンクの無い「幽霊」ポート）の両方のデータポートが現れる。パートナー側は `pair`
  から判定した FPC 番号で自分側と別グループに分け、それぞれ独立に `eth4` から採番する
  （詳細: [netomox-exp/CLAUDE.md](../CLAUDE.md) の「名前空間変換: FW ノード (vSRX) 対応」）

### 変換テーブルの初期化フロー

```
POST /topologies/:network/:snapshot/ns_convert_table
  { "usecase": "<usecase 名 (省略可)>" }          ← 手動上書きは { "convert_table": { ... } }
  (対象は URL の :snapshot。そのトポロジから生成)
        │
        ▼
ConvertTable.load_from_topology(topology_data)
    ├─ NodeNameTable.make_table       ← L3 ノード名マッピングを最初に生成（他テーブルが参照）
    ├─ TermPointNameTable.make_table  ← TP 名マッピング（usecase_params で調整可）
    ├─ OspfProcIdTable.make_table     ← OSPF プロセス ID マッピング
    └─ StaticRouteTpTable.make_table  ← 静的ルートの next-hop インターフェースマッピング
        │
        ▼
ns_convert_table.json として保存
```

## TopologyBuilder のレイヤー依存関係

```
L1L3DataBuilder (layer1)
    edges_layer1.csv, interface_props.csv, node_props.csv, ip_owners.csv
    └─ L2DataBuilder (layer2)
           sw_vlan_props.csv
           └─ L3DataBuilder (layer3)
                  ip_owners.csv, interface_props.csv, routes.csv, node_props.csv (endpoint 判定)
                  vrrp_props.csv, hsrp_props.csv (任意: 無ければ空扱い。L3 TP の fhrp 属性になる)
                  └─ ExpandedL3DataBuilder (layer3 拡張)
                         └─ OspfDataBuilder (ospf_area*)
                                ospf_proc_conf.csv, ospf_area_conf.csv, ospf_intf_conf.csv
                                (FW HA ペア: 同名 IF・同一 IP を持つ相方ノードの ospf_intf_conf を参照し、
                                 名前順で先頭ノード (primary) の cost/network-type/timer/passive を両ノードで共通化)
                                └─ BgpProcDataBuilder (bgp_proc)
                                       bgp_proc_conf.csv, bgp_peer_conf.csv, named_structures.csv
```

L3 ノードの `node_type` は `L3DataBuilder#endpoint_node?` で判定する。ノード名が `*svrN` に一致するか、
`node_props.csv` の `Configuration_Format` が `HOST` (Batfish の host JSON で定義したホスト) の場合は `endpoint`、
それ以外は `node` (セグメントは `segment`)。

各 Builder は `Netomox::PseudoDSL::PNetworks` を生成し、最終的に `to_data` で RFC8345 Hash に変換します。

## 主要データ構造

### topology.json (RFC8345)

```json
{
  "ietf-network:networks": {
    "network": [
      {
        "network-id": "layer1",
        "network-types": { "mddo-topology:mddo-l1-network": {} },
        "node": [
          {
            "node-id": "router1",
            "mddo-topology:mddo-l1-node-attributes": { "os-type": "juniper" },
            "ietf-network-topology:termination-point": [...]
          }
        ],
        "ietf-network-topology:link": [...]
      },
      { "network-id": "layer2", ... },
      { "network-id": "layer3", ... },
      { "network-id": "ospf_area0", ... },
      { "network-id": "bgp_proc", ... },
      { "network-id": "bgp_as", ... }
    ]
  }
}
```

**保存場所:** `$MDDO_TOPOLOGIES_DIR/<network>/<snapshot>/topology.json`

### ns_convert_table.json

```json
{
  "node_name_table": {
    "Seg_192.168.0.0/30": {
      "l3_model":     "Seg-192.168.0.0-30",
      "l1_agent":     "Seg-192-168-0-0-30",
      "l1_principal": "Seg-192-168-0-0-30"
    },
    "regiona-rt1": {
      "l3_model":     "regiona-rt1",
      "l1_agent":     "regiona-rt1",
      "l1_principal": "regiona-rt1"
    }
  },
  "tp_name_table": {
    "regiona-rt1": {
      "ge-0/0/0.0": { "l3_model": "eth1.0", "l1_agent": "eth1", "l1_principal": "eth1" },
      "eth1.0":      { "l3_model": "ge-0/0/0.0", "l1_agent": "ge-0/0/0.0", "l1_principal": "ge-0/0/0.0" }
    },
    "site-a-fw-1": {
      "ge-0/0/1.0": { "l3_model": "ge-0/0/1.0", "l1_agent": "ge-0/0/1", "l1_principal": "eth4" },
      "ge-0/0/2.0": { "l3_model": "ge-0/0/2.0", "l1_agent": "ge-0/0/2", "l1_principal": "eth5" },
      "ge-0/0/0":   { "l3_model": "ge-0/0/0",   "l1_agent": "ge-0/0/0", "l1_principal": "eth3" }
    }
  },
  "ospf_proc_id_table": { ... },
  "static_route_tp_table": { ... }
}
```

**保存場所:** `$MDDO_TOPOLOGIES_DIR/<network>/<snapshot>/ns_convert_table.json`

## 静的検証（StaticVerifier）

各レイヤーに対応した Verifier クラスが共通の検証（リンク対称性、未接続 TP、孤立ノード）を行い、
レイヤー固有の検証を追加します。

| Verifier クラス | 対象レイヤー | 固有検証 |
|-----------------|-------------|---------|
| `Layer1Verifier` | layer1 | — |
| `Layer2Verifier` | layer2 | — |
| `Layer3Verifier` | layer3 | セグメントプレフィックス整合性、IP 重複検出 |
| `OspfAreaVerifier` | ospf_area* | — |
| `BgpProcVerifier` | bgp_proc | — |
| `BgpAsVerifier` | bgp_as | — |

検証結果は `{ severity, target, message }` の配列として返ります。severity は fatal / error / warn / info / debug / unknown の優先順位を持ちます。

## ユースケース: pni_te (PNI Traffic Engineering)

外部 AS とのピアリングインターフェースにおけるトラフィックエンジニアリングを支援するユースケースです。

```
GET /usecases/pni_te/:network/:snapshot/external_as_topology
    │
    ├─ flows/normal.csv          → フロー情報（src/dst サブネット、レート）
    ├─ params.yaml               → usecase 設定（source_as/dest_as の AS 番号、接続情報等）
    └─ topology.json             → 内部 AS トポロジ（self HTTP GET）
            │
            ▼
    BgpAsDataBuilder
        ├─ BgpProcDataBuilder × n (source_as 毎)
        │       └─ Layer3/BgpProc レイヤーの外部 AS トポロジを構築
        └─ BgpProcDataBuilder (dest_as)
            │
            ▼
    外部 AS トポロジ (layer3 + bgp_proc + bgp_as レイヤー) を RFC8345 JSON で返す
```

## 注意点・既知の制約

1. **self-call (localhost:9292 ハードコード):** `helpers_usecase.rb` の `fetch_l3_endpoints` / `fetch_topology_object` は自身の API にリクエストする。ポートが変わると機能しない。

2. **ns_convert_table の事前初期化が必要な API:**
   - `GET /converted_topology`
   - `GET /topology/:layer/batfish_layer1_topology`
   - `GET /topology/:layer/containerlab_topology`
   - `GET /topology/:layer/nodes`
   - `GET /topology/:layer/interfaces`
   - `GET /topology/:layer/config_params` (`if_list[]` に `fhrp` を含む。playground の `crpd.j2` が Junos の `vrrp-group` 生成に使う)

3. **layer_type / verify と layer のルートマッチ順序:** `topology.rb` で `LayerType` と `VerifyLayers` を `Layer` より先にマウントしないと、`/layer_type_ospf` や `/verify` が `:layer = "layer_type_ospf"` / `"verify"` として解釈されてしまう（`/verify` は 404 になる）。

4. **TopologyBuilder の CSV 必須依存:** `generate_data` は複数の CSV ファイルが全て揃っていることを前提とする。ファイルが欠けると例外で終了する。
   ただし `vrrp_props.csv` / `hsrp_props.csv` (L3 TP の `fhrp` 属性の元データ) は例外で、欠けていても空として扱う (これらを出力しない古い queries との互換のため)。

5. **L3→L2 サポート情報の意図的除外:** NamespaceConverter は L3→L2 のサポートリンクを変換後のトポロジに含めない（エミュレーション環境では不要なため）。

6. **`eval` によるCSV配列パース:** `table_base.rb` の `parse_array_string` は `eval` を使用している。信頼できるデータソース（Batfish 出力）のみを対象とすること。

7. **`Layer3Verifier` の入力前提:** セグメントノードのリンクが欠けた（片方向のみの）トポロジでは `NoMethodError` になる（API は 500 を返す）。`ipaddress` gem の `require` を自身では持たず、TopologyBuilder 側の読み込みに依存している。

## テスト構成

自動テストは RSpec (`spec/`)。方針・優先度・実装結果は [test_plan.md](test_plan.md)、実行方法は [README.md](../README.md) を参照。

```
spec/
├── convert_namespace/   # ConvertTable / NamespaceConverter (FW HA の eth 割当て等)
├── convert_topology/    # ContainerLabConverter / BatfishConverter
├── topology_builder/    # TopologyBuilder (Batfish CSV → topology), CSV mapper
├── netoviz2/            # netoviz2 向けの構造 (ID、Model、LayerGraph、Builder、キャッシュ)
├── static_verifier/     # StaticVerifier
├── usecase_deliverer/   # iperf コマンド生成, TinyIPAM
├── api/                 # rack-test による REST API 統合テスト
├── support/             # fixture / golden / API ヘルパー
└── fixtures/            # mddo-fw のコピー (queries, topologies, usecases, golden)
                         #   queries/mddo-fw-fhrp: cr ノード (VRRP) を含む現行 queries のコピー
```

- `MDDO_QUERIES_DIR` / `MDDO_TOPOLOGIES_DIR` / `MDDO_USECASES_DIR` / `MDDO_PROFILES_DIR` は `spec_helper.rb` が一時ディレクトリに向ける（アプリ読み込み前に設定する必要がある）。
- テスト用 gem は Gemfile の optional group `test`。`spec/` 等は `.dockerignore` でコンテナイメージから除外する。
- CI は `.github/workflows/test.yaml` (rubocop + rspec)。push 時は `actions.yaml` から呼ばれ、成功後に image を build/push する。
