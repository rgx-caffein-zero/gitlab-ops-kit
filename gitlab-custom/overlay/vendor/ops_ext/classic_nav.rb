# frozen_string_literal: true

module OpsExt
  # 左メニューを GitLab 14 系の並びにする（ops_ext.yml の classic_navigation.enabled: true のとき）。
  #
  # 19 系の左メニューは、14 系のころのメニュー（プロジェクト情報、リポジトリ、イシュー、…）を
  # 一度作ってから、その中身を「管理・計画・コード…」の分類に移し替えて作られている。
  # ここでは移し替えをせず、14 系のころのメニューをそのまま画面に渡す。
  # 見出しをクリックしたときの動き（そのページへ移動する）などは、画面側の差分 0005 が担う。
  module ClassicNav
    PROJECT_ORDER = %w[
      ProjectInformationMenu RepositoryMenu WorkItemsMenu ExternalIssueTrackerMenu ZentaoMenu
      MergeRequestsMenu CiCdMenu SecurityComplianceMenu DeploymentsMenu MonitorMenu InfrastructureMenu
      PackagesRegistriesMenu ObserveMenu AnalyticsMenu WikiMenu ConfluenceMenu ExternalWikiMenu
      SnippetsMenu SettingsMenu
    ].freeze

    GROUP_ORDER = %w[
      GroupInformationMenu WorkItemsMenu MergeRequestsMenu CiCdMenu KubernetesMenu
      PackagesRegistriesMenu ObservabilityMenu CustomerRelationsMenu SettingsMenu
    ].freeze

    module_function

    def enabled?
      OpsExt::Config.classic_navigation?
    end

    # menus: 14 系のころのメニュー（GitLab の Panel#configure_menus が作ったもの）
    # 並べ替え、名前を 14 系に合わせ、集計のメニュー項目を「イシュー」に足して返す
    def arrange(menus, kind:, dashboard_item: nil)
      order = kind == :group ? GROUP_ORDER : PROJECT_ORDER
      sorted = menus.sort_by.with_index do |menu, i|
        [order.index(short_name(menu)) || order.size, i]
      end

      sorted.each do |menu|
        next unless short_name(menu) == 'WorkItemsMenu'

        rename_issues_menu(menu)
        menu.add_item(dashboard_item) if dashboard_item
      end

      sorted
    end

    def short_name(menu)
      menu.class.name.to_s.split('::').last
    end

    # 「作業アイテム」→「イシュー」、その中の一覧「作業アイテム」→「リスト」（14 系の呼び方）
    # _() は GitLab（gettext_i18n_rails）がすべてのオブジェクトに足している翻訳関数
    def rename_issues_menu(menu)
      issues = _('Issues')
      menu.define_singleton_method(:title) { issues }

      list = _('List')
      menu.renderable_items.each do |item|
        next unless %i[issue_list project_issue_list].include?(item.item_id)

        item.instance_variable_set(:@title, list)
      end
    end

    # Sidebars::{Projects,Groups}::SuperSidebarPanel に差し込む
    module PanelBase
      private

      def ops_classic_configure(base_class, kind, dashboard_item)
        # 14 系のころのメニューを作る（19 系の分類への移し替えはしない）
        base_class.instance_method(:configure_menus).bind_call(self)
        old_menus = @menus
        @menus = []

        # 一番上のプロジェクト名（グループ名）のリンク
        add_menu(::Sidebars::StaticMenu.new(context))
        transform_old_menus(@menus, @scope_menu)

        OpsExt::ClassicNav.arrange(old_menus, kind: kind, dashboard_item: dashboard_item).each do |menu|
          add_menu(menu)
        end
      end
    end

    module ProjectPanel
      include PanelBase

      def configure_menus
        return super unless OpsExt::ClassicNav.enabled?

        ops_classic_configure(::Sidebars::Projects::Panel, :project, OpsExt::Sidebar.project_menu_item(context.project))
      rescue StandardError => e
        Gitlab::ErrorTracking.track_exception(e, ops_ext: 'classic_nav_project')
        @menus = []
        super
      end
    end

    module GroupPanel
      include PanelBase

      def configure_menus
        return super unless OpsExt::ClassicNav.enabled?

        ops_classic_configure(::Sidebars::Groups::Panel, :group, OpsExt::Sidebar.menu_item(context.group))
      rescue StandardError => e
        Gitlab::ErrorTracking.track_exception(e, ops_ext: 'classic_nav_group')
        @menus = []
        super
      end
    end

    # 画面に「14 系の並びで表示する」ことを伝える（画面側の差分 0005 が読む）
    module SidebarsHelperExt
      def super_sidebar_shared_context(panel:, panel_type:)
        data = super
        if OpsExt::ClassicNav.enabled? && %w[project group].include?(panel_type.to_s)
          data = data.merge(ops_classic_nav: true)
        end

        data
      end
    end
  end
end
