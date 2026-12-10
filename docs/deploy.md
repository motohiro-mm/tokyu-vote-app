# デプロイと管理者付与（GitHub Actions）

デプロイと管理者付与は GitHub の Actions タブから行う。手元に Docker や秘密情報を持たなくてよい。
手元から `bin/kamal` で行う場合の手順は本ファイル末尾。

## 構成

| 環境 | URL | Kamal の destination | 備考 |
|---|---|---|---|
| staging | https://stg-tokyu-ranking.3arc.dev | `staging` | Basic 認証と noindex 付き |
| production | https://tokyu-ranking.3arc.dev | `production` | 実行に承認が必要 |

両環境は同じ VPS に同居し、`config/deploy.<環境>.yml` で service 名とボリューム名を分けている。

## デプロイする

1. Actions タブ → **Deploy** → **Run workflow**
2. **Use workflow from** でデプロイしたいブランチを選ぶ（通常は `main`）
3. **デプロイ先** で `staging` か `production` を選んで Run
4. production は Environment の Required reviewers に承認を求める通知が飛ぶ。承認されると続きが動く
5. 完了後に `https://<環境の URL>/up` が 200 を返すことを確認する

ワークフロー（`.github/workflows/deploy.yml`）がやること: Ruby と Kamal を用意 → SSH 鍵と秘密情報を Secrets から書き出す → `bin/kamal deploy -d <環境>`。
イメージはランナー上でビルドして ghcr.io に push し、サーバーが pull して入れ替える。所要時間は 5 分程度。

## 管理者にする

対象の人に、**先にその環境へ GitHub でログインしてもらう**（ログインで `User` が作られる）。

1. Actions タブ → **Grant admin** → **Run workflow**
2. **対象の環境** と **GitHub ユーザー名** を入力して Run
3. ログに「○○ を管理者にしました」と出れば完了。対象の人はログインし直さなくてよい

ワークフロー（`.github/workflows/grant_admin.yml`）は、入力されたユーザー名を GitHub API（`gh api users/<ユーザー名>`）で数値 ID に変換し、稼働中のコンテナで `bin/rails "admin:grant[数値 ID]"`（`lib/tasks/admin.rake`）を実行する。
タスクは ID をログイン時に保存された `uid` と照合する。ユーザー名は改名・解放・再取得ができるため、表示名ではなく ID で引く。
「まだログインしていません」と出たら手順の前提を確認する。「ID を取得できませんでした」と出たら綴りを確認する。

## 初期設定（リポジトリ管理者が一度だけ行う）

### Secrets

Settings → Secrets and variables → Actions で登録する。**Secrets 名は `GITHUB_` で始められない**ため、OAuth の値は `OAUTH_GITHUB_*` という名前にし、`.github/scripts/write_kamal_secrets` が Kamal の期待する名前に書き換える。

| 名前 | 置き場所 | 値 |
|---|---|---|
| `RAILS_MASTER_KEY` | Repository secrets | `config/master.key` の中身 |
| `SSH_PRIVATE_KEY` | Repository secrets | Actions 専用の SSH 秘密鍵（下記） |
| `OAUTH_GITHUB_CLIENT_ID` | Environment `staging` | staging 用 GitHub OAuth App の Client ID |
| `OAUTH_GITHUB_CLIENT_SECRET` | Environment `staging` | 同 Client Secret |
| `STAGING_BASIC_AUTH_PASSWORD` | Environment `staging` | Basic 認証のパスワード |
| `OAUTH_GITHUB_CLIENT_ID` | Environment `production` | production 用 GitHub OAuth App の Client ID |
| `OAUTH_GITHUB_CLIENT_SECRET` | Environment `production` | 同 Client Secret |

Actions の変数（Settings → Secrets and variables → Actions → Variables）:

| 名前 | 値 |
|---|---|
| `SSH_KNOWN_HOSTS` | サーバーのホスト鍵（下記「サーバーのホスト鍵」） |

ghcr.io への push は Actions の `GITHUB_TOKEN` を使うので登録不要。値に `'` は使えない（dotenv の単引用符で囲むため）。

`gh` で登録する例（値を画面に出さずに済む）:

```bash
gh secret set RAILS_MASTER_KEY < config/master.key
```

```bash
gh secret set OAUTH_GITHUB_CLIENT_ID --env staging
```

### Actions 用の SSH 鍵

Actions はパスフレーズを入力できないので、専用の鍵を作ってサーバーの root に登録する。

```bash
ssh-keygen -t ed25519 -N "" -C "github-actions tokyu-vote-app" -f ~/.ssh/tokyu-vote-app-deploy
```

```bash
ssh root@<サーバーの IP> 'cat >> ~/.ssh/authorized_keys' < ~/.ssh/tokyu-vote-app-deploy.pub
```

```bash
gh secret set SSH_PRIVATE_KEY < ~/.ssh/tokyu-vote-app-deploy
```

登録後、手元の秘密鍵は消してよい。サーバーの IP は `config/deploy.<環境>.yml` の `servers.web`。

### サーバーのホスト鍵

Actions は毎回まっさらなランナーで動くため、サーバーのホスト鍵を知らない。実行のたびに `ssh-keyscan` で取り込むと、その時点でサーバーを名乗るものを無条件に信頼してしまうので、一度手元で指紋を確認した鍵を Actions の変数に固定して使う（ホストの公開鍵なので Secrets でなくてよい）。

```bash
ssh-keyscan -t ed25519 <サーバーの IP> 2>/dev/null | tee /tmp/host_key.txt | ssh-keygen -lf -
```

```bash
ssh root@<サーバーの IP> ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub
```

2 つの指紋（`SHA256:...`）が一致することを確かめてから登録する。

```bash
gh variable set SSH_KNOWN_HOSTS < /tmp/host_key.txt
```

サーバーを作り直したときはホスト鍵が変わるので、同じ手順で登録し直す。

### Environments

Settings → Environments に `staging` と `production` を作る。`production` には **Required reviewers**（承認者）を設定し、Deployment branches を `main` に限定する。

### ghcr.io のイメージ

`GITHUB_TOKEN` でイメージを push できるのは、イメージ（Package）がこのリポジトリに紐づいているときだけ。
Actions から最初に push すれば自動で紐づく。手元の PAT で先に push していた場合は、Package settings → **Manage Actions access** でこのリポジトリを Write で追加する。

### 初回だけ手元から行うこと

サーバーの初期化（Docker と kamal-proxy のインストール、証明書の取得）は `bin/kamal setup -d <環境>` を手元から一度行う。2 回目以降は Actions でよい。

## ログの見方

- 「デプロイする」に大量に出る `DEBUG` 行は、Kamal が流す Docker のビルドログ（apt-get や bundle install の進捗）。手元で `bin/kamal deploy` したときと同じもので、異常ではない
- 各ステップ冒頭の `env:` に Secrets の名前が並ぶのは GitHub Actions の仕様。値は `***` に置き換えられる
- ログは実行ページ右上の「...」→ Delete all logs で消せる。放置しても 90 日で自動的に消える

## よくある失敗

| 症状 | 原因 | 対処 |
|---|---|---|
| `Permission denied (publickey)` | 公開鍵が `authorized_keys` に無い、または `SSH_PRIVATE_KEY` が壊れている | 鍵を作り直す。秘密鍵は改行を含めて丸ごと登録する |
| `Host key verification failed` | `SSH_KNOWN_HOSTS` が未登録、またはサーバーを作り直してホスト鍵が変わった | 上記「サーバーのホスト鍵」の手順で登録し直す |
| ghcr.io に `denied` | Package がリポジトリに紐づいていない | 上記「ghcr.io のイメージ」 |
| `GITHUB_CLIENT_ID` が空でログインボタンが出ない | Environment secrets の登録漏れ | `OAUTH_GITHUB_*` を該当 Environment に登録 |
| `ActiveSupport::MessageEncryptor::InvalidMessage` | `RAILS_MASTER_KEY` が違う | 手元の `config/master.key` と一致させる |
| 管理者付与で「まだログインしていません」 | 対象の人が未ログイン | その環境に一度ログインしてもらう |
| 管理者付与で「ID を取得できませんでした」 | ユーザー名の綴りが違う、または GitHub API に届かない | 綴りを確認し、時間をおいて再実行する |

## 手元から行う場合

秘密情報を `.kamal/secrets.<環境>`（gitignore 済み）に置き、Docker Desktop を起動した状態で:

```bash
bin/kamal deploy -d staging
```

```bash
gh api users/<ユーザー名> --jq .id
```

```bash
bin/kamal app exec -d staging --reuse 'bin/rails "admin:grant[数値 ID]"'
```

## データを退避する（zip）

停止前などに、DB と画像を 1 つの zip にまとめて手元へ持ち出す。前提は上記「手元から行う場合」と同じ（`.kamal/secrets.<環境>` と、サーバーへ root で SSH できること）。Docker Desktop は不要。

zip に入るもの（`lib/backup_archive.rb`）:

| zip 内のパス | 中身 |
|---|---|
| `db/production.sqlite3` | primary DB（`config/database.yml` の `database`）。SQLite のバックアップ API でコミット済みの状態を複製する |
| `active_storage/local/...` | Active Storage のファイル（`config/storage.yml` の `local` の `root` からの相対パス）。複製した DB が参照する blob の分だけ入れる |

ログ・`tmp/`・秘密情報（`RAILS_MASTER_KEY` など）は入らない。

### 1. zip を作る

稼働中のコンテナで実行する。実行中に画像の削除などがあるとバックアップに失敗するため、停止後の実行を優先する。

```bash
bin/kamal app exec -d production --reuse 'bin/rails backup:zip'
```

アプリを止めた後なら `--reuse` を外す（同じイメージとボリュームで一時コンテナを起動して実行する）:

```bash
bin/kamal app exec -d production 'bin/rails backup:zip'
```

既定の出力先は `storage/backups/tokyu-vote-app-<環境>-<日時>.zip`。`storage/` はボリュームなので、コンテナを入れ替えても消えない。出力先を変えるときは引数で渡す（`storage/` 配下以外はコンテナと一緒に消える）:

```bash
bin/kamal app exec -d production --reuse 'bin/rails "backup:zip[storage/backups/before-shutdown.zip]"'
```

成功すると zip のパス（`/rails/storage/backups/...`）と画像の件数が出る。複製した DB を基準に画像の存在と checksum を検証する。欠損や不一致があれば失敗し、指定された出力先に zip は作られない。稼働中の画像削除と重なった場合は、アプリを止めて再実行する。

### 2. 手元へコピーする

ボリュームはサーバー上の `/var/lib/docker/volumes/<ボリューム名>/_data` にある。ボリューム名は `config/deploy.<環境>.yml` の `volumes`（production は `tokyu_vote_app_storage`、staging は `tokyu_vote_app_staging_storage`）。

```bash
scp root@<サーバーの IP>:/var/lib/docker/volumes/tokyu_vote_app_storage/_data/backups/<ファイル名>.zip .
```

```bash
unzip -l <ファイル名>.zip
```

### 3. 手元で戻して確かめる

コピーした zip を development で戻し、DB と画像を確かめる（`lib/backup_restore.rb`）。開発サーバーとバックグラウンドジョブを止めてから実行する。戻し先は今の primary DB（`storage/development.sqlite3`）と、zip 内の `active_storage/<サービス名>/` に対応する Disk サービスの root（本番の zip は `local` なので `storage/`）。`db/production.sqlite3` という名前のままではなく、手元の primary DB の場所へ置く。

```bash
bin/rails "backup:restore[<ファイル名>.zip]"
```

`users` や `events` に行があると上書きせず止まる。捨ててよいときだけ `FORCE=1` を付ける。production（staging を含む）では実行しない（明示的に許可するときだけ `ALLOW_BACKUP_RESTORE=1`）。

```bash
FORCE=1 bin/rails "backup:restore[<ファイル名>.zip]"
```

DB の ZIP CRC と `integrity_check`、画像の checksum を一時領域で検証してから書き換える。欠損や不一致があれば既存の DB と画像を保持したまま失敗する。書き換え中にエラーが出た場合は、上書きした画像を元に戻す。自動で元に戻せなかったファイルは、表示された退避先に残る。成功すると `integrity_check: ok` と復元した画像の件数が出る。

手元での復元が成功したら、サーバー上の zip は消してよい（アプリを止めた後は `--reuse` を外す）。

```bash
bin/kamal app exec -d production --reuse 'rm storage/backups/<ファイル名>.zip'
```

## 結果を HTML に書き出す（アーカイブ）

結果を公開した回（状態が「結果公開」か「終了」）を、静的な HTML 一式として書き出す（`lib/archive_export.rb`）。書き出したフォルダをリポジトリの `archive-site/archives/<slug>/` に入れる。

書き出しは状態の変更とは別の操作で、状態は変わらない。管理画面のイベント詳細の「HTML に書き出す」から行う。手元ではコマンドでもよい（先に Tailwind の CSS をビルドする）。

```bash
bin/rails "export:archive[<slug>]"
```

`storage/archives/<slug>/` に次のファイルができる。前回書き出したその回のフォルダは消して作り直す（ほかの回のフォルダには触らない）。

| ファイル | 公開後の URL |
|---|---|
| `index.html` | `/archives/<slug>/`（全部門のエントリーと結果。回の入口） |
| `results.html` | `/archives/<slug>/results`（`index.html` と同じ内容。`?category=food` が付いていればその部門までスクロールする） |
| `entries/<id>/result.html` | `/archives/<slug>/entries/<id>/result` |
| `talks/<id>/result.html` | `/archives/<slug>/talks/<id>/result` |
| `assets/` | CSS・JS・ロゴ・画像の縮小版（元ファイルは入れない） |

リンクと画像は相対パスになっている。Cloudflare Pages は `/archives/<slug>/results` で `results.html` を配信する。

DB だけを戻して `storage/` を戻していないと、画像のファイルが見つからずに止まる（前回の書き出しはそのまま残る）。手元で書き出すときは、DB と画像の両方を戻してから行う。

## イベント期間外の静的サイト

Cloudflare Pages の公開ディレクトリは `archive-site/`。直下の `index.html` は `/` に、各回のアーカイブは `/archives/<slug>/` に配信する。旧 `/events/<slug>/...` は `archive-site/_redirects` で `/archives/<slug>/...` へ転送する。Rails の稼働中も、イベントを「終了」にすると Rails が同じ URL へ転送するため、先に転送先で結果が読めることを確認する。

更新は [Cloudflare Pages の `tokyu-ranking` プロジェクト](https://dash.cloudflare.com/73b61861899f6b5116e33bc984625b85/pages/view/tokyu-ranking) に手動で Direct Upload する。GitHub の `main` にマージしても、デプロイは自動では実行されない。通常の更新では、既存プロジェクトの **Production** デプロイを更新する。

### 1. アップロード用の ZIP を作る

公開するコミットをチェックアウトし、リポジトリルートで実行する。`HEAD:archive-site` は、そのコミットに含まれる静的サイト全体を指す。既存の回も含めて毎回まとめてアップロードする。

```bash
archive_commit=$(git rev-parse HEAD) &&
archive_upload_dir=$(mktemp -d) &&
archive_zip="$archive_upload_dir/tokyu-ranking-${archive_commit}.zip" &&
git archive --format=zip --output="$archive_zip" "${archive_commit}:archive-site" &&
unzip -tq "$archive_zip" &&
unzip -Z1 "$archive_zip" &&
printf 'Upload ZIP: %s\n' "$archive_zip"
```

一覧で ZIP の直下に `index.html`、`404.html`、`_redirects` があり、各回のファイルが `archives/<slug>/` にあることを確認する。`archive-site/` 自体を包む階層は作らない。

### 2. Cloudflare Pages にアップロードする

1. 本番公開の承認を得る。承認を求めるときは、対象プロジェクト `tokyu-ranking`、対象ドメイン `tokyu-ranking.3arc.dev`、公開するコミットと変更内容を示す。
2. Cloudflare にログインし、**Workers & Pages → tokyu-ranking → デプロイ** を開く。現在の **Production** のデプロイIDまたは詳細ページのURLを控える。
3. **デプロイを作成する（Create deployment）** を押し、**プロダクション（Production）** を選ぶ。
4. ZIP 用のファイル選択ボタン（日本語UIでは **完全なコンテンツ**）から、手順1で表示されたパスのZIPを選ぶ。
5. すべてのファイルがアップロードされたことを確認し、**保存してデプロイする（Save and deploy）** を押す。成功画面が出たら **デプロイ** 一覧で新しい版が **Production** になったことを確認し、デプロイIDを控える。

### 3. 本番を確認する

| 確認先 | 期待する結果 |
|---|---|
| `https://tokyu-ranking.3arc.dev/` | 認証なしで `200`。更新した回へのリンクがある |
| `/archives/<slug>/` と画像・詳細ページ | `200`。結果と画像が表示される |
| `/events/<slug>/results?category=food` | クエリを保ったまま `/archives/<slug>/results?category=food` へ `302` |

ブラウザーでトップから更新した回に移動し、ロゴでトップに戻れることも確認する。旧URLの転送は `curl -sS -D - -o /dev/null 'https://tokyu-ranking.3arc.dev/events/tqrk17/results?category=food'` のように、転送を追わずに `Location` を見る。

切り戻す場合は、本番作業の承認範囲を確認し、**デプロイ → 全デプロイ** で控えた版の **その他の操作 → このデプロイにロールバック（Rollback to this deployment）** を選ぶ。切り戻し後も同じURLを確認する。 [Cloudflare Pages のロールバック](https://developers.cloudflare.com/pages/configuration/rollbacks/)

初回の切り替えでは、Pages のURLで案内・結果・旧URLの転送を確認してから、`tokyu-ranking.3arc.dev` を Pages に接続する。投票アプリの停止は、本番ドメインで確認が通った後に行う。
