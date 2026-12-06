# VDGGG Harness Adapter Contract

VDGGG 本体は特定のコーディングエージェント（ハーネス）に依存しません。
新しいハーネス（`pi`, `DeepSeekHarness`, `codex`, `claude`, 自前 API ワーカー等）を繋ぐには、`adapters/<name>.sh` に以下の契約を満たす実行可能スクリプトを 1 ファイル追加するだけです。

## 入力環境変数（ランナーが必ず設定）

| 変数 | 必須 | 説明 |
| :--- | :--- | :--- |
| `VDGGG_WORKTREE` | 必須 | 作業対象の隔離 worktree ディレクトリ（絶対パス） |
| `VDGGG_PROMPT_FILE` | 必須 | 今回の 1 工程の指示プロンプトファイル（絶対パス） |
| `VDGGG_OUTPUT_FILE` | 必須 | ワーカーの最終応答・標準出力を保存するファイルパス |
| `VDGGG_STAGE` | 必須 | 工程名（`investigate` / `plan` / `implement` / `review`） |
| `VDGGG_TIMEOUT_SEC` | 必須 | タイムアウト秒数（既定 `600`） |
| `VDGGG_MODEL` | 任意 | モデル ID（空ならハーネス既定） |
| `VDGGG_API_BASE` | 任意 | ローカル LLM エンドポイント（例: `http://127.0.0.1:8077/v1`） |

## 終了コード契約

- `0`: 工程完了（ランナーが次の決定論的検証へ進む）
- `124`: タイムアウト（ランナーがリトライ対象として扱う）
- その他非 0: 実行失敗（ログを `dead-ends.md` 等へ記録しリトライまたは `NEEDS_HUMAN`）

## 実装ルール

1. `cd "$VDGGG_WORKTREE"` してから実行する。
2. 対話入力を待たない（必ず非対話・バッチモードで起動する）。
3. `VDGGG_OUTPUT_FILE` へ結果またはログを必ず書き出す。
4. 不可逆な git 操作（`main` への push 等）は `lib/guard.sh` のフックで物理ブロックされる前提で、ワーカー自体は余計な承認待ちをしない。
