# frozen_string_literal: true

module OpsExt
  # ラベルの排他制御（Premium のスコープ付きラベルと同じ考え方）
  #
  # 同じ分類のラベルが 2 つ以上になったら、今回の操作で追加されたものを残し、
  # 既に付いていた同じ分類のラベルを外す。
  # 今回の操作で同じ分類のラベルが複数追加された場合は、要求の中で最後に指定されたものを残す。
  # 今回の操作で何も追加されていない分類は触らない（以前からの重複は scripts/check.py で検出する）。
  #
  # GitLab に依存しない純粋なロジックなので、単体テストができる。
  module ExclusiveLabels
    module_function

    # new_ids        : 保存しようとしているラベル ID の一覧
    # existing_ids   : 保存前に付いていたラベル ID の一覧
    # requested_order: 今回の要求でラベルが指定された順（後ろほど新しい）
    # titles         : ラベル ID → ラベル名
    # groups         : ExclusiveGroup の一覧
    # 戻り値         : [排他制御後のラベル ID 一覧, 外したラベル ID 一覧]
    def apply(new_ids:, existing_ids:, requested_order:, titles:, groups:)
      result = new_ids.dup
      removed = []
      added = new_ids - existing_ids

      groups.each do |group|
        in_group = result.select { |id| group.include?(titles[id]) }
        next if in_group.size <= 1

        added_in_group = in_group & added
        next if added_in_group.empty?

        keep = added_in_group.max_by { |id| requested_order.rindex(id) || -1 }
        drop = in_group - [keep]
        result -= drop
        removed.concat(drop)
      end

      [result, removed]
    end
  end
end
