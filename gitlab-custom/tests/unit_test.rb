# frozen_string_literal: true

# OpsExt の単体テスト（GitLab なしで動く）
#   ruby tests/unit_test.rb
#
# GitLab のクラス（Issue、Label、Issuable::Callbacks::Labels など）は最小限の偽物で置き換え、
# 差し込み処理（prepend）を含めて動きを確かめる。

require 'minitest/autorun'
require 'tmpdir'
require 'uri'

# ---- GitLab の偽物 -------------------------------------------------------------
module Gitlab
  module AppLogger
    def self.warn(msg) = $stderr.puts("[AppLogger] #{msg}")
  end

  module ErrorTracking
    @errors = []
    class << self
      attr_reader :errors

      def track_exception(e, **) = @errors << e
    end
  end
end

class Object
  def blank? = respond_to?(:empty?) ? empty? : !self
  def try(name, *args) = respond_to?(name) ? public_send(name, *args) : nil
end

class FakeLabel
  attr_reader :id, :title

  def initialize(id, title)
    @id = id
    @title = title
  end
end

LABELS = [
  'アラート受付', 'アラート対応中', '経過観察', '問い合わせ受付', '開発受付', '開発中', 'レビュー中',
  '種別:アラート', '種別:問い合わせ', '種別:不具合', '優先度:高', '優先度:低', '再発'
].each_with_index.map { |t, i| FakeLabel.new(i + 1, t) }

def lid(title) = LABELS.find { |l| l.title == title }.id

class Label
  Relation = Struct.new(:ids) do
    def pluck(*) = ids.map { |id| l = LABELS.find { |x| x.id == id }; [l.id, l.title] }
  end

  def self.where(id:) = Relation.new(Array(id))
end

class Issue
  attr_accessor :label_ids, :description, :confidential, :project

  def initialize(label_ids: [], new_record: true)
    @label_ids = label_ids
    @new_record = new_record
    @confidential = false
  end

  def new_record? = @new_record
  def resource_parent = :project
end

# 本物の MergeRequest は Issue の子クラスではない
class MergeRequest
  attr_accessor :label_ids

  def initialize(label_ids: [], new_record: false)
    @label_ids = label_ids
    @new_record = new_record
  end

  def new_record? = @new_record
end

module Labels
  class AvailableLabelsService
    def initialize(_user, _parent, params) = (@params = params)

    def find_or_create_by_titles(key, find_only: false)
      Array(@params.delete(key)).filter_map { |t| LABELS.find { |l| l.title == t } }
    end
  end
end

module Issuable
  module Callbacks
    class Base
      attr_reader :issuable, :current_user, :params

      def initialize(issuable:, params:, current_user: nil)
        @issuable = issuable
        @params = params
        @current_user = current_user
      end

      def before_create; end
    end

    # 本物と同じく、label_ids（全置換）と add/remove_label_ids から新しいラベルを計算する
    class Labels < Base
      def after_initialize
        issuable.label_ids = compute_new_label_ids
      end

      private

      def compute_new_label_ids
        ids = params[:label_ids] || issuable.label_ids
        ids |= params[:add_label_ids] if params[:add_label_ids]
        ids -= params[:remove_label_ids] if params[:remove_label_ids]
        ids
      end
    end
  end
end

FakeBlob = Struct.new(:data)
FakeRepo = Struct.new(:files) do
  def blob_at(_branch, path) = files[path] && FakeBlob.new(files[path])
end
FakeProject = Struct.new(:default_branch, :repository)

# ---- 読み込み ------------------------------------------------------------------
require_relative '../overlay/vendor/ops_ext/ops_ext'
Issuable::Callbacks::Labels.prepend(OpsExt::LabelsCallback)

CONFIG = {
  'enabled' => true,
  'exclusive_label_groups' => [
    { 'name' => '状態', 'labels' => %w[アラート受付 アラート対応中 経過観察 問い合わせ受付 開発受付 開発中 レビュー中] },
    { 'name' => '種別', 'prefix' => '種別:' },
    { 'name' => '優先度', 'prefix' => '優先度:' }
  ],
  'issue_completion' => [
    { 'status_labels' => %w[アラート受付 アラート対応中 経過観察], 'add_labels' => ['種別:アラート'],
      'template' => 'Alert', 'confidential' => false },
    { 'status_labels' => %w[問い合わせ受付], 'add_labels' => ['種別:問い合わせ'],
      'template' => 'Inquiry', 'confidential' => true }
  ]
}.freeze

ALERT_TEMPLATE = <<~MD
  ## 概要

  - 発生日時:

  ```
  /label ~"これはコードブロックなので残す"
  ```

  /label ~"種別:アラート" ~"アラート対応中"
MD

module Helpers
  def ids(*titles) = titles.map { |t| lid(t) }
  def titles_of(ids_list) = ids_list.map { |id| LABELS.find { |l| l.id == id }.title }.sort

  # ラベルの更新（既存のイシュー）
  def update(existing, **params)
    issue = Issue.new(label_ids: ids(*existing), new_record: false)
    Issuable::Callbacks::Labels.new(issuable: issue, params: params).after_initialize
    titles_of(issue.label_ids)
  end

  # イシューの作成（ボードの「＋」など）
  def create(description: nil, **params)
    issue = Issue.new
    issue.description = description
    issue.project = FakeProject.new('main', FakeRepo.new({
      '.gitlab/issue_templates/Alert.md' => ALERT_TEMPLATE,
      '.gitlab/issue_templates/Inquiry.md' => "## 受付\n\n/label ~\"種別:問い合わせ\"\n/confidential\n"
    }))
    cb = Issuable::Callbacks::Labels.new(issuable: issue, params: params)
    cb.after_initialize
    cb.before_create
    issue
  end
end

# ---- テスト --------------------------------------------------------------------
class ExclusiveLabelsTest < Minitest::Test
  include Helpers

  def setup = OpsExt::Config.override!(CONFIG)

  def test_新しく付けた状態ラベルが残り古いほうが外れる
    assert_equal titles_of(ids('開発受付', '種別:アラート')),
                 update(%w[アラート対応中 種別:アラート], add_label_ids: ids('開発受付'))
  end

  def test_優先度も排他になる
    assert_equal titles_of(ids('優先度:低')), update(%w[優先度:高], add_label_ids: ids('優先度:低'))
  end

  def test_分類が違うラベルは残る
    assert_equal titles_of(ids('開発中', '種別:不具合', '優先度:高', '再発')),
                 update(%w[開発中 種別:不具合 優先度:高], add_label_ids: ids('再発'))
  end

  def test_全置換で2つ指定されたら後ろに書かれたほうが残る
    assert_equal titles_of(ids('レビュー中')), update(%w[開発中], label_ids: ids('開発受付', 'レビュー中'))
  end

  def test_ボードの列移動の動き（足して外す）でも1つになる
    assert_equal titles_of(ids('レビュー中')),
                 update(%w[開発中], add_label_ids: ids('レビュー中'), remove_label_ids: ids('開発中'))
  end

  def test_以前からの重複で今回触っていない分類はそのまま
    assert_equal titles_of(ids('開発中', 'レビュー中', '再発')), update(%w[開発中 レビュー中], add_label_ids: ids('再発'))
  end

  def test_無効にすると何もしない
    OpsExt::Config.override!(CONFIG.merge('enabled' => false))
    assert_equal titles_of(ids('優先度:高', '優先度:低')), update(%w[優先度:高], add_label_ids: ids('優先度:低'))
  end

  def test_イシュー以外（MR）には効かない
    mr = MergeRequest.new(label_ids: ids('優先度:高'), new_record: false)
    Issuable::Callbacks::Labels.new(issuable: mr, params: { add_label_ids: ids('優先度:低') }).after_initialize
    assert_equal titles_of(ids('優先度:高', '優先度:低')), titles_of(mr.label_ids)
  end
end

class CompletionTest < Minitest::Test
  include Helpers

  def setup = OpsExt::Config.override!(CONFIG)

  def test_ボードのアラート受付で作ると種別とテンプレートが入る
    issue = create(label_ids: ids('アラート受付'))
    assert_equal titles_of(ids('アラート受付', '種別:アラート')), titles_of(issue.label_ids)
    assert_includes issue.description, '## 概要'
    refute_includes issue.description, '/label ~"種別:アラート"'
    assert_includes issue.description, '/label ~"これはコードブロックなので残す"'
    refute issue.confidential
  end

  def test_問い合わせは機密になる
    issue = create(label_ids: ids('問い合わせ受付'))
    assert issue.confidential
    assert_equal titles_of(ids('問い合わせ受付', '種別:問い合わせ')), titles_of(issue.label_ids)
    refute_includes issue.description, '/confidential'
  end

  def test_説明が入っていればテンプレートで上書きしない
    issue = create(description: '手で書いた説明', label_ids: ids('アラート受付'))
    assert_equal '手で書いた説明', issue.description
  end

  def test_既に種別があれば追加しない
    issue = create(label_ids: ids('アラート受付', '種別:不具合'))
    assert_equal titles_of(ids('アラート受付', '種別:不具合')), titles_of(issue.label_ids)
  end

  def test_補完ルールのない列では何もしない
    issue = create(label_ids: ids('開発受付'))
    assert_equal titles_of(ids('開発受付')), titles_of(issue.label_ids)
    assert_nil issue.description
  end

  def test_テンプレートがリポジトリにない場合はラベルだけ付ける
    issue = Issue.new
    issue.project = FakeProject.new('main', FakeRepo.new({}))
    cb = Issuable::Callbacks::Labels.new(issuable: issue, params: { label_ids: ids('アラート受付') })
    cb.after_initialize
    cb.before_create
    assert_nil issue.description
    assert_equal titles_of(ids('アラート受付', '種別:アラート')), titles_of(issue.label_ids)
  end
end

class ConfigTest < Minitest::Test
  def teardown
    ENV.delete('OPS_EXT_CONFIG')
    OpsExt::Config.reset!
  end

  def test_ファイルがなければ無効
    ENV['OPS_EXT_CONFIG'] = '/nonexistent/ops_ext.yml'
    OpsExt::Config.reset!
    refute OpsExt::Config.enabled?
  end

  def test_ファイルを更新すると読み直す
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'ops_ext.yml')
      ENV['OPS_EXT_CONFIG'] = path
      OpsExt::Config.reset!
      File.write(path, "enabled: true\n")
      assert OpsExt::Config.enabled?
      File.write(path, "enabled: false\n")
      File.utime(Time.now + 5, Time.now + 5, path)
      refute OpsExt::Config.enabled?
    end
  end

  def test_壊れたファイルは無効扱い
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'ops_ext.yml')
      File.write(path, "enabled: [\n")
      ENV['OPS_EXT_CONFIG'] = path
      OpsExt::Config.reset!
      refute OpsExt::Config.enabled?
    end
  end

  def test_生成した設定ファイルを読める
    ENV['OPS_EXT_CONFIG'] = File.expand_path('../config/ops_ext.yml', __dir__)
    OpsExt::Config.reset!
    assert OpsExt::Config.enabled?
    status = OpsExt::Config.exclusive_groups.first
    assert status.include?('アラート受付')
    assert OpsExt::Config.exclusive_groups.any? { |g| g.include?('優先度:緊急') }
    rules = OpsExt::Config.completion_rules
    assert_equal 4, rules.size
    # 開発・作業ボードのルールはラベルもテンプレートも自動では付けない（画面で種別を選ぶ）
    dev = rules.find { |r| r.status_labels.include?('開発受付') }
    assert_empty dev.add_labels
    assert_nil dev.template
  end
end

class BoardFilterStoreTest < Minitest::Test
  def with_store
    Dir.mktmpdir do |dir|
      yield OpsExt::BoardFilterStore.new(dir: File.join(dir, 'board_filters'), group_id: 10)
    end
  end

  def test_自分用と共有の見え方
    with_store do |s|
      s.create(name: '自分の担当', visibility: 'private', board: 'g/ai-ocr/-/boards/1', query: 'assignee_username=a', owner_id: 1, owner_name: 'A')
      s.create(name: '緊急のみ', visibility: 'shared', board: 'g/ai-ocr/-/boards/1', query: '?label_name[]=優先度:緊急', owner_id: 1, owner_name: 'A')
      assert_equal %w[自分の担当 緊急のみ], s.visible_to(1).map { |f| f['name'] }
      assert_equal %w[緊急のみ], s.visible_to(2).map { |f| f['name'] }
      assert_equal 'label_name[]=優先度:緊急', s.visible_to(2).first['query'], '先頭の ? は取り除く'
    end
  end

  def test_ボードで絞り込める
    with_store do |s|
      s.create(name: 'x', visibility: 'shared', board: 'b1', query: '', owner_id: 1, owner_name: 'A')
      s.create(name: 'y', visibility: 'shared', board: 'b2', query: '', owner_id: 1, owner_name: 'A')
      assert_equal %w[y], s.visible_to(1, board: 'b2').map { |f| f['name'] }
    end
  end

  def test_入力チェック
    with_store do |s|
      assert_raises(OpsExt::BoardFilterStore::Error) { s.create(name: ' ', visibility: 'shared', board: 'b', query: '', owner_id: 1, owner_name: 'A') }
      assert_raises(OpsExt::BoardFilterStore::Error) { s.create(name: 'x', visibility: 'public', board: 'b', query: '', owner_id: 1, owner_name: 'A') }
      assert_raises(OpsExt::BoardFilterStore::Error) { s.create(name: 'x', visibility: 'shared', board: '', query: '', owner_id: 1, owner_name: 'A') }
      assert_raises(OpsExt::BoardFilterStore::Error) { s.create(name: 'x' * 101, visibility: 'shared', board: 'b', query: '', owner_id: 1, owner_name: 'A') }
    end
  end

  def test_削除の権限
    with_store do |s|
      mine = s.create(name: 'x', visibility: 'private', board: 'b', query: '', owner_id: 1, owner_name: 'A')
      shared = s.create(name: 'y', visibility: 'shared', board: 'b', query: '', owner_id: 1, owner_name: 'A')
      assert_raises(OpsExt::BoardFilterStore::Error) { s.delete(id: mine['id'], user_id: 2, can_delete_shared: true) }
      assert_raises(OpsExt::BoardFilterStore::Error) { s.delete(id: shared['id'], user_id: 2, can_delete_shared: false) }
      s.delete(id: shared['id'], user_id: 2, can_delete_shared: true)
      s.delete(id: mine['id'], user_id: 1, can_delete_shared: false)
      assert_empty s.visible_to(1)
    end
  end

  def test_同時に保存しても消えない
    with_store do |s|
      threads = 10.times.map do |i|
        Thread.new { s.create(name: "f#{i}", visibility: 'shared', board: 'b', query: '', owner_id: 1, owner_name: 'A') }
      end
      threads.each(&:join)
      assert_equal 10, s.visible_to(1).size
    end
  end
end

class DashboardConfigTest < Minitest::Test
  def test_集計画面の設定が生成されている
    ENV['OPS_EXT_CONFIG'] = File.expand_path('../config/ops_ext.yml', __dir__)
    OpsExt::Config.reset!
    d = OpsExt::Config.dashboard
    assert_equal true, d['enabled']
    assert_includes d['development_status_labels'], '完了'
    assert_equal 16, d['status_labels'].size
    assert_equal '種別:アラート', d['alert_type']
  ensure
    ENV.delete('OPS_EXT_CONFIG')
    OpsExt::Config.reset!
  end
end

# ---- 左メニューを 14 系の並びにする（ClassicNav） -----------------------------------
class Object
  def _(text) = "訳:#{text}" unless method_defined?(:_)
end

module Sidebars
  class MenuItem
    attr_reader :title, :item_id, :link

    def initialize(title:, item_id: nil, link: nil, **) = (@title = title; @item_id = item_id; @link = link)
  end

  class Menu
    attr_reader :context

    def initialize(context, title: nil, items: [])
      @context = context
      @title = title || self.class.name.split('::').last
      @items = items
    end

    def title = @title
    def add_item(item) = @items << item
    def renderable_items = @items
  end

  class StaticMenu < Menu; end

  module Projects
    module Menus
      %w[ProjectInformationMenu RepositoryMenu WorkItemsMenu MergeRequestsMenu CiCdMenu
         DeploymentsMenu PackagesRegistriesMenu InfrastructureMenu MonitorMenu SnippetsMenu SettingsMenu]
        .each { |n| const_set(n, Class.new(Sidebars::Menu)) }
    end

    # 19.6.2 と同じ並び（パッケージ → インフラ → モニター）で 14 系のころのメニューを作る
    class Panel
      attr_reader :context

      def initialize(context)
        @context = context
        @menus = []
        configure_menus
      end

      def menus = @menus
      def add_menu(menu) = @menus << menu

      def configure_menus
        @scope_menu = :scope
        add_menu(Menus::ProjectInformationMenu.new(context))
        add_menu(Menus::RepositoryMenu.new(context))
        add_menu(Menus::WorkItemsMenu.new(context, title: '作業アイテム', items: [
          Sidebars::MenuItem.new(title: '作業アイテム', item_id: :project_issue_list),
          Sidebars::MenuItem.new(title: 'ボード', item_id: :boards)
        ]))
        add_menu(Menus::MergeRequestsMenu.new(context))
        add_menu(Menus::CiCdMenu.new(context))
        add_menu(Menus::DeploymentsMenu.new(context))
        add_menu(Menus::PackagesRegistriesMenu.new(context))
        add_menu(Menus::InfrastructureMenu.new(context))
        add_menu(Menus::MonitorMenu.new(context))
        add_menu(Menus::SnippetsMenu.new(context))
        add_menu(Menus::SettingsMenu.new(context))
      end

      # 本物は 14 系のメニューの中身を 19 系の分類へ移し替える。ここでは分類名だけ並べる
      def transform_old_menus(current, *_old)
        current.first.add_item(Sidebars::MenuItem.new(title: 'プロジェクト名', item_id: :project_overview))
      end
    end

    class SuperSidebarPanel < Panel
      def configure_menus
        super
        @menus = [Sidebars::StaticMenu.new(context)]
        %w[管理 計画 コード ビルド 設定].each { |t| add_menu(Sidebars::Menu.new(context, title: t)) }
      end
    end
  end
end

Sidebars::Projects::SuperSidebarPanel.prepend(OpsExt::ClassicNav::ProjectPanel)

module FakeSidebarsHelper
  def super_sidebar_shared_context(panel:, panel_type:) = { panel_type: panel_type }
end

class FakeHelperHost
  include FakeSidebarsHelper
  prepend OpsExt::ClassicNav::SidebarsHelperExt
end

class ClassicNavTest < Minitest::Test
  FakeContext = Struct.new(:project)
  FakeProjectObj = Struct.new(:group)

  def setup = OpsExt::Config.override!({ 'enabled' => true, 'classic_navigation' => { 'enabled' => true } })
  def teardown = OpsExt::Config.reset!

  def titles(panel) = panel.menus.map(&:title)
  def panel = Sidebars::Projects::SuperSidebarPanel.new(FakeContext.new(FakeProjectObj.new(nil)))

  def test_無効なら19系の分類のまま
    OpsExt::Config.override!({ 'enabled' => true })
    assert_equal %w[StaticMenu 管理 計画 コード ビルド 設定], titles(panel)
  end

  def test_有効なら14系の並びになる
    assert_equal %w[StaticMenu ProjectInformationMenu RepositoryMenu 訳:Issues MergeRequestsMenu CiCdMenu
                    DeploymentsMenu MonitorMenu InfrastructureMenu PackagesRegistriesMenu SnippetsMenu SettingsMenu],
      titles(panel)
  end

  def test_一番上にプロジェクト名のリンクが残る
    assert_equal ['プロジェクト名'], panel.menus.first.renderable_items.map(&:title)
  end

  def test_イシューの中の一覧はリストという名前になる
    issues = panel.menus.find { |m| m.is_a?(Sidebars::Projects::Menus::WorkItemsMenu) }
    assert_equal %w[訳:List ボード], issues.renderable_items.map(&:title)
  end

  def test_集計のメニュー項目をイシューに足せる
    menus = [Sidebars::Projects::Menus::WorkItemsMenu.new(nil, title: '作業アイテム')]
    item = Sidebars::MenuItem.new(title: '集計', item_id: :ops_dashboard)
    arranged = OpsExt::ClassicNav.arrange(menus, kind: :project, dashboard_item: item)
    assert_equal ['集計'], arranged.first.renderable_items.map(&:title)
  end

  def test_拡張全体を無効にすると14系の並びも無効
    OpsExt::Config.override!({ 'enabled' => false, 'classic_navigation' => { 'enabled' => true } })
    assert_equal %w[StaticMenu 管理 計画 コード ビルド 設定], titles(panel)
  end

  def test_画面にはプロジェクトとグループのときだけ知らせる
    host = FakeHelperHost.new
    assert_equal true, host.super_sidebar_shared_context(panel: nil, panel_type: 'project')[:ops_classic_nav]
    assert_equal true, host.super_sidebar_shared_context(panel: nil, panel_type: 'group')[:ops_classic_nav]
    assert_nil host.super_sidebar_shared_context(panel: nil, panel_type: 'your_work')[:ops_classic_nav]
    OpsExt::Config.override!({ 'enabled' => true })
    assert_nil host.super_sidebar_shared_context(panel: nil, panel_type: 'project')[:ops_classic_nav]
  end
end

# ---- 「計画」メニューの「集計」（Sidebar）と、集計画面の補助 ------------------------------
module Gitlab
  Settings = Struct.new(:gitlab)
  GitlabSettings = Struct.new(:relative_url_root)
  @relative_url_root = ''
  class << self
    attr_accessor :relative_url_root

    def config = Settings.new(GitlabSettings.new(relative_url_root))
  end
end

class SidebarMenuItemTest < Minitest::Test
  FakeGroup = Struct.new(:full_path)
  FakeProj = Struct.new(:full_path, :group)

  def setup
    Gitlab.relative_url_root = ''
    OpsExt::Config.override!({ 'enabled' => true, 'dashboard' => { 'enabled' => true, 'menu_title' => '集計' } })
  end

  def teardown
    Gitlab.relative_url_root = ''
    OpsExt::Config.reset!
  end

  def test_グループのメニュー
    item = OpsExt::Sidebar.menu_item(FakeGroup.new('maintenance'))
    assert_equal '集計', item.title
    assert_equal :ops_dashboard, item.item_id
  end

  def test_リポジトリから開くとリポジトリで絞り込むリンクになる
    Gitlab.relative_url_root = '/gitlab'
    item = OpsExt::Sidebar.project_menu_item(FakeProj.new('maintenance/ai-ocr', FakeGroup.new('maintenance')))
    assert_equal '/gitlab/groups/maintenance/-/ops_dashboard?project=maintenance%2Fai-ocr', item.link
  end

  def test_個人のリポジトリには出さない
    assert_nil OpsExt::Sidebar.project_menu_item(FakeProj.new('root/x', nil))
  end

  def test_集計画面か拡張全体が無効なら出さない
    OpsExt::Config.override!({ 'enabled' => true, 'dashboard' => { 'enabled' => false } })
    assert_nil OpsExt::Sidebar.menu_item(FakeGroup.new('g'))
    OpsExt::Config.override!({ 'enabled' => false, 'dashboard' => { 'enabled' => true } })
    assert_nil OpsExt::Sidebar.menu_item(FakeGroup.new('g'))
  end

  def test_メニュー名の既定値
    OpsExt::Config.override!({ 'enabled' => true, 'dashboard' => { 'enabled' => true } })
    assert_equal '集計', OpsExt::Config.dashboard_title
  end

  def test_画面のファイルの版はBUILD_INFOで変わる
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'BUILD_INFO')
      OpsExt.send(:remove_const, :BUILD_INFO_PATH)
      OpsExt.const_set(:BUILD_INFO_PATH, path)
      assert_equal '0', OpsExt.asset_version
      File.write(path, "ops_revision=1\n")
      v1 = OpsExt.asset_version
      File.write(path, "ops_revision=2\n")
      refute_equal v1, OpsExt.asset_version
      assert_equal 12, v1.length
    end
  end
end
