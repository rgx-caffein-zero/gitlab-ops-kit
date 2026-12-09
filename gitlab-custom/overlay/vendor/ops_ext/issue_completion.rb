# frozen_string_literal: true

module OpsExt
  # 起票時の補完
  #
  # ボードの「＋」から作ったイシューは、列のラベル（状態ラベル）しか付かない。
  # そこで、付いている状態ラベルから設定の補完ルールを探し、作成時に次を行う。
  #   - add_labels のラベルを付ける（同じ分類のラベルが既にあれば付けない）
  #   - 説明が空なら、テンプレート（.gitlab/issue_templates/<template>.md）の本文を入れる
  #     （テンプレート内のクイックアクションの行は取り除く。ラベルと機密は設定で付けるため）
  #   - confidential: true なら機密にする
  module IssueCompletion
    QUICK_ACTION_LINE = %r{\A/[a-z_]+(\s|\z)}

    module_function

    # titles に合う最初のルール
    def rule_for(titles, rules)
      rules.find { |rule| rule.match?(titles) }
    end

    # 追加すべきラベル名（既に同じ分類のラベルがあるものは除く）
    def labels_to_add(rule, titles, groups)
      rule.add_labels.reject do |label|
        next true if titles.include?(label)

        group = groups.find { |g| g.include?(label) }
        group && titles.any? { |t| group.include?(t) }
      end
    end

    # テンプレート本文からクイックアクションの行を取り除く（コードブロック内は残す）
    def strip_quick_actions(text)
      in_code = false
      lines = text.to_s.each_line.reject do |line|
        in_code = !in_code if line.lstrip.start_with?('```')
        !in_code && line.match?(QUICK_ACTION_LINE)
      end
      lines.join.rstrip + "\n"
    end

    # リポジトリからテンプレートを読む（見つからなければ nil）
    def template_body(project, name)
      return nil if project.nil? || name.nil?

      branch = project.default_branch
      return nil if branch.nil?

      blob = project.repository.blob_at(branch, ".gitlab/issue_templates/#{name}.md")
      blob&.data
    rescue StandardError => e
      Gitlab::AppLogger.warn("ops_ext: テンプレート #{name} を読めませんでした: #{e.class}: #{e.message}")
      nil
    end
  end
end
