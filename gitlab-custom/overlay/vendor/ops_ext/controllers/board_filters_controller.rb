# frozen_string_literal: true

module OpsExt
  # ボードの絞り込みの保存先 API（グループ単位）
  #
  #   GET    /groups/<グループ>/-/ops_board_filters?board=<ボード>   見える絞り込みの一覧
  #   POST   /groups/<グループ>/-/ops_board_filters                  保存（name, visibility, board, query）
  #   DELETE /groups/<グループ>/-/ops_board_filters/<id>             削除
  #
  # 権限
  #   一覧・自分用（private）の保存: グループを見られる人（ログイン必須）
  #   共有（shared）の保存          : グループの Developer 以上
  #   削除                          : 自分が保存したもの。共有のものはメンテナー以上なら誰のものでも
  class BoardFiltersController < ::Groups::ApplicationController
    before_action :authenticate_user!
    before_action :ensure_enabled!

    feature_category :team_planning
    urgency :low

    def index
      render json: { filters: store.visible_to(current_user.id, board: params[:board].presence) }
    end

    def create
      if params[:visibility] == 'shared' && !member_at_least?(::Gitlab::Access::DEVELOPER)
        return render json: { message: '共有の絞り込みを保存するには、グループの Developer 以上の権限が必要です' },
          status: :forbidden
      end

      filter = store.create(
        name: params[:name], visibility: params[:visibility], board: params[:board], query: params[:query],
        owner_id: current_user.id, owner_name: current_user.name
      )
      render json: { filter: filter }, status: :created
    rescue OpsExt::BoardFilterStore::Error => e
      render json: { message: e.message }, status: :unprocessable_entity
    end

    def destroy
      store.delete(id: params[:id].to_s, user_id: current_user.id,
        can_delete_shared: member_at_least?(::Gitlab::Access::MAINTAINER))
      head :no_content
    rescue OpsExt::BoardFilterStore::Error => e
      render json: { message: e.message }, status: :unprocessable_entity
    end

    private

    def ensure_enabled!
      render json: { message: 'not enabled' }, status: :not_found unless OpsExt::Config.enabled?
    end

    def member_at_least?(level)
      current_user.can_admin_all_resources? || group.max_member_access_for_user(current_user) >= level
    end

    def store
      @store ||= OpsExt::BoardFilterStore.new(
        dir: File.join(Gitlab.config.shared.path, 'ops_ext', 'board_filters'),
        group_id: group.root_ancestor.id
      )
    end
  end
end
