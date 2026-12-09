# frozen_string_literal: true

require 'json'
require 'fileutils'
require 'securerandom'
require 'time'

module OpsExt
  # ボードの絞り込みの保存先（グループごとに 1 つの JSON ファイル）
  #
  # 保存場所: <GitLab の shared ディレクトリ>/ops_ext/board_filters/group_<グループID>.json
  #   Omnibus（コンテナ含む）では /var/opt/gitlab/gitlab-rails/shared/ops_ext/board_filters/
  #
  # 1 件の形:
  #   { id, name, visibility: "private" | "shared", owner_id, owner_name, board, query, created_at }
  #   board : どのボードの絞り込みか（例: "maintenance/ai-ocr/-/boards/12"）
  #   query : ボードの URL のクエリ文字列（例: "label_name[]=優先度:高&assignee_username=tanaka"）
  #
  # GitLab に依存しない純粋なクラスなので、単体テストができる。
  class BoardFilterStore
    VISIBILITIES = %w[private shared].freeze
    MAX_FILTERS_PER_GROUP = 500
    MAX_NAME_LENGTH = 100
    MAX_QUERY_LENGTH = 2000
    MAX_BOARD_LENGTH = 500

    class Error < StandardError; end

    def initialize(dir:, group_id:)
      @path = File.join(dir, "group_#{Integer(group_id)}.json")
    end

    # その人に見える絞り込み（共有されたもの + 自分の非公開のもの）
    def visible_to(user_id, board: nil)
      read.select do |f|
        (f['visibility'] == 'shared' || f['owner_id'] == user_id) && (board.nil? || f['board'] == board)
      end
    end

    def create(name:, visibility:, board:, query:, owner_id:, owner_name:)
      name = name.to_s.strip
      visibility = visibility.to_s
      board = board.to_s.strip
      query = query.to_s.sub(/\A\?/, '')

      raise Error, '名前を入力してください' if name.empty?
      raise Error, "名前は#{MAX_NAME_LENGTH}文字以内にしてください" if name.length > MAX_NAME_LENGTH
      raise Error, '公開範囲が正しくありません' unless VISIBILITIES.include?(visibility)
      raise Error, 'ボードが指定されていません' if board.empty? || board.length > MAX_BOARD_LENGTH
      raise Error, '絞り込みの条件が長すぎます' if query.length > MAX_QUERY_LENGTH

      filter = {
        'id' => SecureRandom.uuid,
        'name' => name,
        'visibility' => visibility,
        'owner_id' => owner_id,
        'owner_name' => owner_name.to_s,
        'board' => board,
        'query' => query,
        'created_at' => Time.now.utc.iso8601
      }

      update do |filters|
        raise Error, "保存できる件数（#{MAX_FILTERS_PER_GROUP}件）を超えています" if filters.size >= MAX_FILTERS_PER_GROUP

        filters << filter
      end
      filter
    end

    # can_delete_shared: 共有の絞り込みを他人のものでも削除できるか（メンテナー以上）
    def delete(id:, user_id:, can_delete_shared:)
      deleted = nil
      update do |filters|
        target = filters.find { |f| f['id'] == id }
        raise Error, '見つかりません' unless target

        allowed = target['owner_id'] == user_id || (target['visibility'] == 'shared' && can_delete_shared)
        raise Error, '削除する権限がありません' unless allowed

        filters.delete(target)
        deleted = target
      end
      deleted
    end

    private

    def read
      return [] unless File.exist?(@path)

      File.open(@path, 'r:UTF-8') do |f|
        f.flock(File::LOCK_SH)
        parse(f.read)
      end
    end

    # 排他ロックを取って読み、ブロックで変更し、書き戻す
    def update
      FileUtils.mkdir_p(File.dirname(@path))
      File.open(@path, File::RDWR | File::CREAT, 0o640, encoding: 'UTF-8') do |f|
        f.flock(File::LOCK_EX)
        filters = parse(f.read)
        yield filters
        f.rewind
        f.truncate(0)
        f.write(JSON.pretty_generate('filters' => filters))
        f.flush
      end
    end

    def parse(text)
      return [] if text.to_s.strip.empty?

      Array(JSON.parse(text)['filters'])
    rescue JSON::ParserError
      raise Error, '保存ファイルが壊れています。管理者に連絡してください'
    end
  end
end
