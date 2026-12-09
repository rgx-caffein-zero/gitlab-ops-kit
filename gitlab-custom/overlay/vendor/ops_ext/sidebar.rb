# frozen_string_literal: true

module OpsExt
  # サイドバーの「計画」メニューに「集計」を追加する
  module Sidebar
    module_function

    # group: 集計するグループ、project: リポジトリから開いたときに最初から絞り込むリポジトリ
    # 集計画面が無効のとき、グループがないとき（個人のリポジトリ）は nil
    def menu_item(group, project: nil)
      return nil unless group && OpsExt::Config.dashboard_enabled?

      link = "#{OpsExt.relative_url_root}/groups/#{group.full_path}/-/ops_dashboard"
      link += "?#{URI.encode_www_form(project: project.full_path)}" if project

      ::Sidebars::MenuItem.new(
        title: OpsExt::Config.dashboard_title,
        link: link,
        active_routes: {},
        item_id: :ops_dashboard,
        sprite_icon: OpsExt::Config.dashboard['icon'] || 'chart'
      )
    end

    def project_menu_item(project)
      menu_item(project.group, project: project)
    end

    module GroupPlanMenu
      def configure_menu_items
        result = super
        item = OpsExt::Sidebar.menu_item(context.group)
        add_item(item) if item
        result
      rescue StandardError => e
        Gitlab::ErrorTracking.track_exception(e, ops_ext: 'group_plan_menu')
        result
      end
    end

    module ProjectPlanMenu
      def configure_menu_items
        result = super
        item = OpsExt::Sidebar.project_menu_item(context.project)
        add_item(item) if item
        result
      rescue StandardError => e
        Gitlab::ErrorTracking.track_exception(e, ops_ext: 'project_plan_menu')
        result
      end
    end
  end
end
