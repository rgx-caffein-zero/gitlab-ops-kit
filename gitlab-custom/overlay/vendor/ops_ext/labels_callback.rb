# frozen_string_literal: true

module OpsExt
  # Issuable::Callbacks::Labels に差し込む処理。
  #
  # GitLab のラベルの付け外しは、画面（イシュー・作業アイテム・ボード）、API、
  # クイックアクション、一括更新のいずれも Issuable::Callbacks::Labels#compute_new_label_ids を通る。
  # ここで排他制御と起票時の補完を行う。
  module LabelsCallback
    def before_create
      super
      return unless ops_ext_target?

      rule = OpsExt::IssueCompletion.rule_for(ops_ext_titles(issuable.label_ids), OpsExt::Config.completion_rules)
      return unless rule

      issuable.confidential = true if rule.confidential

      return unless rule.template && issuable.description.to_s.strip.empty?

      body = OpsExt::IssueCompletion.template_body(issuable.try(:project), rule.template)
      issuable.description = OpsExt::IssueCompletion.strip_quick_actions(body) if body
    rescue StandardError => e
      # 補完に失敗しても、イシューの作成は止めない
      Gitlab::ErrorTracking.track_exception(e, ops_ext: 'before_create')
    end

    private

    def compute_new_label_ids
      new_ids = super
      return new_ids unless ops_ext_target?

      existing_ids = issuable.label_ids || []
      order = Array(params[:label_ids]) + Array(params[:add_label_ids])

      new_ids = ops_ext_complete_labels(new_ids) if issuable.new_record?

      titles = ops_ext_title_map(new_ids)
      result, _removed = OpsExt::ExclusiveLabels.apply(
        new_ids: new_ids,
        existing_ids: existing_ids,
        requested_order: order,
        titles: titles,
        groups: OpsExt::Config.exclusive_groups
      )
      result
    rescue StandardError => e
      # 拡張の不具合でラベルの保存自体が失敗しないよう、元の結果を返す
      Gitlab::ErrorTracking.track_exception(e, ops_ext: 'compute_new_label_ids')
      new_ids
    end

    # 状態ラベルから決まるラベル（種別など）を付け足す
    def ops_ext_complete_labels(ids)
      titles = ops_ext_titles(ids)
      rule = OpsExt::IssueCompletion.rule_for(titles, OpsExt::Config.completion_rules)
      return ids unless rule

      to_add = OpsExt::IssueCompletion.labels_to_add(rule, titles, OpsExt::Config.exclusive_groups)
      return ids if to_add.empty?

      found = ::Labels::AvailableLabelsService
        .new(current_user, issuable.resource_parent, { ops_ext_labels: to_add })
        .find_or_create_by_titles(:ops_ext_labels, find_only: true)
      ids | found.map(&:id)
    end

    def ops_ext_target?
      OpsExt::Config.enabled? && issuable.is_a?(::Issue)
    end

    def ops_ext_title_map(ids)
      return {} if ids.blank?

      ::Label.where(id: ids).pluck(:id, :title).to_h
    end

    def ops_ext_titles(ids)
      ops_ext_title_map(ids).values
    end
  end
end
