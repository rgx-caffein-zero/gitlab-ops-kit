# frozen_string_literal: true

module OpsExt
  # 集計画面（グループ単位）
  #   GET /groups/<グループ>/-/ops_dashboard[?project=<リポジトリのパス>]
  #
  # GitLab の画面の枠（ヘッダー・サイドバー）の中に表示する。
  # 集計そのものはブラウザ側（public/ops-dashboard/*.js）で、見ている人の権限で GitLab の API を呼んで行う。
  class DashboardController < ::Groups::ApplicationController
    before_action :authenticate_user!
    before_action :ensure_enabled!

    prepend_view_path File.expand_path('../views', __dir__)

    feature_category :team_planning
    urgency :low

    def show
      root = OpsExt.relative_url_root
      @ops_dashboard_title = OpsExt::Config.dashboard_title
      @ops_asset_base = "#{root}/ops-dashboard"
      @ops_asset_version = OpsExt.asset_version
      @ops_dashboard_config = OpsExt::Config.dashboard.merge(
        'menu_title' => @ops_dashboard_title,
        'group_id' => group.id,
        'group_path' => group.full_path,
        'group_name' => group.full_name,
        'api_base' => "#{root}/api/v4",
        'web_base' => root,
        'initial_project' => params[:project].to_s
      )
      render 'ops_ext/dashboard/show'
    end

    private

    def ensure_enabled!
      render_404 unless OpsExt::Config.dashboard_enabled?
    end
  end
end
