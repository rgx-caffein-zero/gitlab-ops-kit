# frozen_string_literal: true

# gitlab-custom: 保守運用向けの独自拡張を読み込む。
# 拡張を無効にするには、/etc/gitlab/ops_ext.yml で enabled: false にする（再起動不要）。
# このファイルと vendor/ops_ext/ を削除すれば、拡張を完全に取り除ける（要再起動）。

require Rails.root.join('vendor/ops_ext/ops_ext').to_s

# 独自の URL（集計画面、ボードの絞り込みの保存先）。GitLab の URL 定義より先に評価させる
Rails.application.routes.prepend do
  OpsExt::Routes.draw(self)
end

Rails.application.config.to_prepare do
  targets = {
    'Issuable::Callbacks::Labels' => OpsExt::LabelsCallback,
    'Sidebars::Groups::SuperSidebarMenus::PlanMenu' => OpsExt::Sidebar::GroupPlanMenu,
    'Sidebars::Projects::SuperSidebarMenus::PlanMenu' => OpsExt::Sidebar::ProjectPlanMenu,
    # 左メニューを 14 系の並びにする（classic_navigation.enabled: true のときだけ動く）
    'Sidebars::Projects::SuperSidebarPanel' => OpsExt::ClassicNav::ProjectPanel,
    'Sidebars::Groups::SuperSidebarPanel' => OpsExt::ClassicNav::GroupPanel,
    'SidebarsHelper' => OpsExt::ClassicNav::SidebarsHelperExt
  }

  targets.each do |class_name, mod|
    klass = class_name.safe_constantize
    if klass.nil?
      # バージョンアップでクラスがなくなった場合は、その拡張だけ無効にして GitLab は起動させる
      Gitlab::AppLogger.warn("ops_ext: #{class_name} が見つからないため、この拡張は無効です")
      next
    end

    klass.prepend(mod) unless klass.ancestors.include?(mod)
  end

  # 画面（コントローラ）は GitLab のクラスを継承するので、GitLab のクラスが読み込まれた後に読み込む
  load Rails.root.join('vendor/ops_ext/controllers/config_controller.rb').to_s

  if '::Groups::ApplicationController'.safe_constantize
    load Rails.root.join('vendor/ops_ext/controllers/dashboard_controller.rb').to_s
    load Rails.root.join('vendor/ops_ext/controllers/board_filters_controller.rb').to_s
  else
    Gitlab::AppLogger.warn('ops_ext: Groups::ApplicationController が見つからないため、集計画面は無効です')
  end
end

# 何らかの理由で URL 定義が先に読み込まれていた場合は、読み込み直して独自の URL を反映する
Rails.application.config.after_initialize do
  Rails.application.reload_routes! unless OpsExt::Routes.loaded?
end
