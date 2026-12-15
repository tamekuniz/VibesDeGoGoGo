# VibesDeGoGoGo! (VDGGG)

**VibesDeGoGo! (VDGG)** を下位エンジンにした、**手離れ最優先・ローカル LLM 主体・ハーネス非依存**の自律ソフトウェアファクトリー。

- **可逆なら止まらない**: `git worktree`＋専用ブランチ＋Draft PR 止まり。迷いは `assumptions.md` に記録して完走する。
- **不可逆操作は物理ブロック**: `main` / `master` への直 push や `--force` push を git `pre-push` フックで拒否する。
- **外側駆動**: 状態機械（`vdgg-loop.sh`）・テスト実行・`acceptance` 判定・`git` 操作はすべて外側ランナーが握り、ローカル LLM には 1 工程ずつ新品セッションで渡す。
- **ハーネス非依存**: 30 行の薄いアダプター（`adapters/CONTRACT.md`）で `pi` / `DeepSeekHarness` / `codex` / `claude` 等を差し替え可能。

## クイックスタート

```bash
# 1. 環境確認
./bin/vdggg doctor

# 2. 既存リポジトリの Issue をノータッチで Draft PR まで完走（既定でバックグラウンド実行）
./bin/vdggg issue 42 --repo /path/to/your-repo

# 3. 既存 PR の CI 失敗・レビューコメントを修正して push
./bin/vdggg pr 18 --repo /path/to/your-repo

# 4. 状態・ログ・最終レポート確認 / 再開 / 停止
./bin/vdggg status
./bin/vdggg logs <job-id> -f
./bin/vdggg report <job-id>
./bin/vdggg resume <job-id>
./bin/vdggg abort <job-id>
```

## 設定

`~/.config/vdggg/config.env` または対象リポジトリ直下の `.vdggg.env`（任意）で上書きできます。

```bash
VDGG_REPO="$HOME/Project/tamekuniz/VibesDeGoGo"
VDGGG_ADAPTER="pi"            # adapters/<name>.sh
VDGGG_MODEL=""                # 空ならハーネス既定モデル
VDGGG_MAX_RETRIES_PER_TASK=5
VDGGG_MAX_JOB_MINUTES=45
VDGGG_WORKER_TIMEOUT_SEC=600
VDGGG_AUTO_START_LMS=1        # 1=LM Studio 停止時に lms server start
VDGGG_USE_KEEPALIVE_RELAY=1   # 1=VDGG keepalive-relay.mjs を自動起動
VDGGG_NOTIFY=1                # 1=macOS 完了通知
VDGGG_MCP_REPOS=""            # dots にジョブ開始を許可するリポジトリ（: 区切り）
```

## OpenAI dots から使う（MCP）

`mcp/server.py` は、dots が計画とレビューを担当し、VDGGG に実装を任せるための stdio MCP サーバーです。追加の依存はありません。

| ツール | 動作 |
| --- | --- |
| `vdggg_list_repos` | ジョブを開始できるリポジトリの一覧を返す |
| `vdggg_start_job` | 計画（`## T1: ...` 形式）を渡してジョブを開始する。`kind=pr` なら既存 PR の差し戻しになる |
| `vdggg_status` | ジョブの一覧または詳細を返す |
| `vdggg_get_diff` / `vdggg_get_report` | レビュー用の差分とレポートを返す |

VDGG が `dots` 席に対応した版なら、`vdgg_list_requests` などの VDGG 用ツールも同じサーバーから使えます。

1. `~/.config/vdggg/config.env` に、dots に操作を許可するリポジトリを絶対パスで書きます（`:` 区切り）。空のままならジョブは開始できません。

   ```bash
   VDGGG_MCP_REPOS="$HOME/Project/app-a:$HOME/Project/app-b"
   ```

2. [Platform](https://platform.openai.com/settings/organization/tunnels) でトンネルを作り、[tunnel-client](https://github.com/openai/tunnel-client/releases/latest) の `--mcp-command` に `python3 /絶対パス/mcp/server.py` を指定して起動します。
3. [ChatGPT のプラグイン画面](https://chatgpt.com/plugins)で「カスタム MCP サーバーを追加」を選び、トンネルを指定します。認証は「認証なし」です。

同時に動くジョブは1つです。任意のコマンドを実行するツールと、`main` に push するツールはありません。許可したリポジトリのジョブ情報・差分・レポートは OpenAI に送られます。

**ワーカーは隔離されていません。** ジョブのワーカーはあなたのユーザー権限でシェルを使うため、悪意のある計画なら、ローカルのファイルや鍵を読んだり、`git push --no-verify` で pre-push フックを避けたりできます。許可するリポジトリでは、GitHub のブランチ保護で `main` への直接 push を禁止してください。

手元の CLI でも `vdggg issue 42 --plan plan.md` と `vdggg diff <job-id>` を使えます。

## テスト

```bash
bash tests/run-all.sh
```

詳細は [DESIGN.md](DESIGN.md) と [adapters/CONTRACT.md](adapters/CONTRACT.md) を参照。
