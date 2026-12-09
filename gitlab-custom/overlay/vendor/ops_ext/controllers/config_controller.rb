# frozen_string_literal: true

module OpsExt
  # 改造した画面（ボードの「＋」、ラベル選択欄など）が使う設定を返す
  #   GET /-/ops_ext/config.json
  # ログインしている人なら誰でも読める（ラベル名とテンプレート名だけで、秘密の情報は含まない）。
  class ConfigController < ::ApplicationController
    before_action :authenticate_user!

    feature_category :team_planning
    urgency :low

    def show
      unless OpsExt::Config.enabled?
        return render json: { enabled: false }
      end

      dashboard = OpsExt::Config.dashboard
      render json: {
        enabled: true,
        exclusive_label_groups: Array(OpsExt::Config.current['exclusive_label_groups']),
        issue_completion: Array(OpsExt::Config.current['issue_completion']),
        type_labels: Array(dashboard['type_labels']),
        priority_labels: Array(dashboard['priority_labels']),
        board_filters_enabled: true
      }
    end
  end
end
