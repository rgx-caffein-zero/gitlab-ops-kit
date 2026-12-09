# frozen_string_literal: true

module OpsExt
  # 独自の URL（GitLab の URL 定義の先頭に差し込む。グループの URL の書き方は config/routes/group.rb と同じ）
  module Routes
    module_function

    def draw(map)
      map.get '-/ops_ext/config', to: 'ops_ext/config#show', as: :ops_ext_config, defaults: { format: :json }

      map.scope(path: 'groups/*group_id/-', constraints: { group_id: ::Gitlab::PathRegex.full_namespace_route_regex }) do
        map.get 'ops_dashboard', to: 'ops_ext/dashboard#show', as: :ops_ext_group_dashboard
        map.get 'ops_board_filters', to: 'ops_ext/board_filters#index', as: :ops_ext_group_board_filters,
          defaults: { format: :json }
        map.post 'ops_board_filters', to: 'ops_ext/board_filters#create', defaults: { format: :json }
        map.delete 'ops_board_filters/:id', to: 'ops_ext/board_filters#destroy', as: :ops_ext_group_board_filter,
          defaults: { format: :json }
      end
    end

    def loaded?
      Rails.application.routes.named_routes.key?(:ops_ext_group_dashboard)
    end
  end
end
