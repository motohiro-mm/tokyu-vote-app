source "https://rubygems.org"

ruby file: ".ruby-version"

# Bundle edge Rails instead: gem "rails", github: "rails/rails", branch: "main"
gem "rails", "~> 8.1.4"
# The modern asset pipeline for Rails [https://github.com/rails/propshaft]
gem "propshaft"
# Use sqlite3 as the database for Active Record
gem "sqlite3", ">= 2.1"
# Use the Puma web server [https://github.com/puma/puma]
gem "puma", ">= 5.0"
# Use JavaScript with ESM import maps [https://github.com/rails/importmap-rails]
gem "importmap-rails"
# Hotwire's SPA-like page accelerator [https://turbo.hotwired.dev]
gem "turbo-rails"
# Hotwire's modest JavaScript framework [https://stimulus.hotwired.dev]
gem "stimulus-rails"
# Use Tailwind CSS [https://github.com/rails/tailwindcss-rails]
gem "tailwindcss-rails"

# Use Active Model has_secure_password [https://guides.rubyonrails.org/active_model_basics.html#securepassword]
gem "bcrypt", "~> 3.1.7"

# GitHub OAuth による認証
gem "omniauth"
gem "omniauth-github"
# OmniAuth の CVE-2015-9284（GET によるログイン CSRF）対策
gem "omniauth-rails_csrf_protection"

# LT候補の CSV 一括登録。Ruby 3.4 から csv は bundled gem になり、Gemfile に書かないと読み込めない
gem "csv"

# backup:zip で DB と画像を 1 つの zip にまとめる。本番イメージに zip コマンドは入っていない
gem "rubyzip", require: false

# バリデーションエラーなど Rails 同梱メッセージの日本語訳
gem "rails-i18n"

# Windows does not include zoneinfo files, so bundle the tzinfo-data gem
gem "tzinfo-data", platforms: %i[ windows jruby ]

# activesupport 8.1.3 は json 3 と組み合わせるとセッションの復号が壊れたため 2 系に固定していた。
# 8.1.4 で直ったので上限を外す
gem "json"

# Reduces boot times through caching; required in config/boot.rb
gem "bootsnap", require: false

# Deploy this application anywhere as a Docker container [https://kamal-deploy.org]
gem "kamal", require: false

# Add HTTP asset caching/compression and X-Sendfile acceleration to Puma [https://github.com/basecamp/thruster/]
gem "thruster", require: false

# Use Active Storage variants [https://guides.rubyonrails.org/active_storage_overview.html#transforming-images]
gem "image_processing", "~> 2.2"
# image_processing 2.x は処理系の gem を依存に含めなくなった。画像の検証と縮小版は Vips で行うため明示する
# 読み込みは image_processing に任せる（起動時に libvips を要求すると、libvips の無い CI ジョブが落ちる）
gem "ruby-vips", "~> 2.2", require: false

group :development, :test do
  # See https://guides.rubyonrails.org/debugging_rails_applications.html#debugging-with-the-debug-gem
  gem "debug", platforms: %i[ mri windows ], require: "debug/prelude"

  # テストフレームワーク
  gem "rspec-rails"
  gem "factory_bot_rails"

  # Audits gems for known security defects (use config/bundler-audit.yml to ignore issues)
  gem "bundler-audit", require: false

  # Static analysis for security vulnerabilities [https://brakemanscanner.org/]
  gem "brakeman", require: false

  # Omakase Ruby styling [https://github.com/rails/rubocop-rails-omakase/]
  gem "rubocop-rails-omakase", require: false
end

group :development do
  # Use console on exceptions pages [https://github.com/rails/web-console]
  gem "web-console"

  # 手元の GitHub OAuth などの環境変数を .env から読む（.env* は gitignore 済み）。
  # test に入れると手元の .env の値がテストに漏れるため development だけにする
  gem "dotenv-rails"

  # ERB のフォーマット・Lint
  gem "erb_lint", require: false
end
