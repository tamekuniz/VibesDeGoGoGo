# VibesDeGoGoGo! (VDGGG) 設計書

## 1. 設計原則

1. **可逆なら絶対に止まらない（Two-Way Door）**
   - `git worktree`＋専用ブランチ＋Draft PR 止まりの範囲はすべて可逆。設計の分岐や依存追加で人間待ちにせず、判断と根拠を `assumptions.md` に記録して完走する。
2. **不可逆操作は物理ブロック**
   - `main` / `master` への直 push、`--force` push、PR merge は git hook とラッパー側で物理拒否する。
3. **主導権の反転（外側駆動）**
   - 状態遷移（`vdgg-loop.sh`）・テスト実行・`acceptance` 判定・`git` 操作は外側ランナー（`lib/runner.sh`）が実行する。
   - ローカル LLM ワーカーは 1 工程・1 タスクごとに新品セッションで起動・破棄する。
4. **ハーネス非依存（Thin Executor Adapter）**
   - `adapters/CONTRACT.md` の契約を満たす 20〜40 行のラッパーで、週替わりで進化するハーネス（`pi`, `DeepSeekHarness`, `codex`, `claude` 等）を差し替え可能にする。
5. **手離れ最優先**
   - `lms` / `keepalive-relay` 自動起動、バックグラウンド完走、サーキットブレーカー、macOS 通知、`HANDOFF.md` 自動生成。

## 2. 2 階層アーキテクチャ

- **Phase 1（実装対象）**: Line B（既存リポの Issue / PR をローカル LLM でノータッチ完走する中層ランナー＋下層 VDGG 連携＋薄いアダプター）
- **Phase 2（拡張予定）**: Line A（Grill me → `CONTRACT.md` / `milestones.json` → 標準 Web 金型＋Playwright 実起動 E2E 検品で HBExtra 級 Web サービスをマイルストーン単位で完走）

## 3. VDGG との境界

- **VDGG 再利用**: `vdgg-loop.sh`、`core/vdgg-state-core.sh`、`core/vdgg-evidence.sh`、`relay/keepalive-relay.mjs`
- **VDGGG 新規層**: `bin/vdggg`、`lib/{config,job,worktree,guard,runtime,intake-gh,runner,deliver,handoff,notify}.sh`、`adapters/*.sh`、`prompts/*.md`

## 4. セキュリティ境界

- Line B は既定で **自分のアカウント（`gh api user -q .login`）が作成した Issue / PR のみ** 受理する（`--allow-external` で明示解除可）。
- Issue / PR 本文・コメントはプロンプト内で `<untrusted_issue_data>` 境界に閉じ込め、データとして扱う。
