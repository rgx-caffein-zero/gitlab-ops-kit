# frozen_string_literal: true

# OpsExt: 保守運用向けの GitLab 独自拡張（gitlab-custom）
#
# GitLab 本体のファイルは書き換えず、このディレクトリのファイルと
# config/initializers/zz_ops_ext.rb を追加するだけで動く。
# 設定は /etc/gitlab/ops_ext.yml（環境変数 OPS_EXT_CONFIG で変更可）。
# 設定ファイルがない、または enabled: false のときは何もしない。

require 'digest'
require 'yaml'

module OpsExt
  DEFAULT_CONFIG_PATH = '/etc/gitlab/ops_ext.yml'
  DEFAULT_DASHBOARD_TITLE = '集計'
  BUILD_INFO_PATH = File.expand_path('BUILD_INFO', __dir__)

  module_function

  # GitLab をサブディレクトリ（https://example.com/gitlab など）で動かしているときの先頭のパス。なければ ''
  def relative_url_root
    Gitlab.config.gitlab.relative_url_root.to_s
  end

  # 集計画面のスクリプト・CSS の URL に付ける版（改造を入れ替えるとブラウザのキャッシュが切り替わる）
  def asset_version
    return '0' unless File.exist?(BUILD_INFO_PATH)

    Digest::SHA256.hexdigest(File.read(BUILD_INFO_PATH))[0, 12]
  end

  # 設定ファイルの読み込み。ファイルの更新時刻が変わったら読み直す（GitLab の再起動は不要）
  module Config
    @mutex = Mutex.new
    @cache = nil
    @mtime = nil

    class << self
      def path
        ENV.fetch('OPS_EXT_CONFIG', DEFAULT_CONFIG_PATH)
      end

      def current
        return @cache if @mtime == :override

        mtime = File.exist?(path) ? File.mtime(path) : nil
        return @cache if @cache && mtime == @mtime

        @mutex.synchronize do
          @mtime = mtime
          @cache = mtime ? load_file : {}
        end
      end

      def enabled?
        current['enabled'] == true
      end

      def exclusive_groups
        Array(current['exclusive_label_groups']).map { |g| ExclusiveGroup.new(g) }
      end

      def completion_rules
        Array(current['issue_completion']).map { |r| CompletionRule.new(r) }
      end

      def dashboard
        current['dashboard'] || {}
      end

      # 集計画面（とメニューの「集計」）を出すか
      def dashboard_enabled?
        enabled? && dashboard['enabled'] == true
      end

      def dashboard_title
        title = dashboard['menu_title'].to_s
        title.empty? ? DEFAULT_DASHBOARD_TITLE : title
      end

      # 左メニューを 14 系の並び（プロジェクト情報、リポジトリ、イシュー、…、設定）にする
      def classic_navigation?
        enabled? && (current['classic_navigation'] || {})['enabled'] == true
      end

      # テスト用: 設定を直接与える
      def override!(hash)
        @mutex.synchronize do
          @cache = hash
          @mtime = :override
        end
      end

      def reset!
        @mutex.synchronize do
          @cache = nil
          @mtime = nil
        end
      end

      private

      def load_file
        data = YAML.safe_load(File.read(path), aliases: false) || {}
        data.is_a?(Hash) ? data : {}
      rescue StandardError => e
        warn_log("ops_ext: 設定ファイルを読めませんでした（#{path}）: #{e.class}: #{e.message}")
        {}
      end

      def warn_log(message)
        if defined?(Gitlab::AppLogger)
          Gitlab::AppLogger.warn(message)
        else
          warn(message)
        end
      end
    end
  end

  # 排他にするラベルの分類（labels: で列挙するか、prefix: で前方一致）
  class ExclusiveGroup
    attr_reader :name

    def initialize(hash)
      @name = hash['name'].to_s
      @labels = Array(hash['labels']).map(&:to_s)
      @prefix = hash['prefix'].to_s
    end

    def include?(title)
      return false if title.nil?
      return true if @labels.include?(title)

      !@prefix.empty? && title.start_with?(@prefix)
    end
  end

  # 起票時の補完ルール（状態ラベル → 付けるラベル・テンプレート・機密）
  class CompletionRule
    attr_reader :status_labels, :add_labels, :template, :confidential

    def initialize(hash)
      @status_labels = Array(hash['status_labels']).map(&:to_s)
      @add_labels = Array(hash['add_labels']).map(&:to_s)
      @template = hash['template'].to_s.empty? ? nil : hash['template'].to_s
      @confidential = hash['confidential'] == true
    end

    def match?(titles)
      (status_labels & titles).any?
    end
  end
end

require_relative 'exclusive_labels'
require_relative 'issue_completion'
require_relative 'labels_callback'
require_relative 'sidebar'
require_relative 'classic_nav'
require_relative 'board_filter_store'
require_relative 'routes'
