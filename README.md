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
```

## テスト

```bash
bash tests/run-all.sh
```

詳細は [DESIGN.md](DESIGN.md) と [adapters/CONTRACT.md](adapters/CONTRACT.md) を参照。
