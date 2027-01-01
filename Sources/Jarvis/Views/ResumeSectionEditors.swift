import SwiftUI

struct ResumeBasicInfoEditor: View {
    @Binding var draft: ResumeDocument

    var body: some View {
        VStack(alignment: .leading, spacing: JarvisSpacing.itemGap) {
            ResumeTextField(title: "姓名", placeholder: "请输入姓名", text: $draft.basicInfo.name)
            ResumeTextField(title: "职位标题", placeholder: "请输入职位标题", text: $draft.basicInfo.headline)
            ResumeTextField(title: "所在地", placeholder: "请输入所在地", text: $draft.basicInfo.location)
            ResumeTextField(title: "联系方式", placeholder: "请输入联系方式", text: $draft.basicInfo.email)
            HStack(spacing: JarvisSpacing.controlGap) {
                ResumeTextField(title: "岗位状态", placeholder: "请输入岗位状态", text: $draft.basicInfo.jobStatus)
                ResumeTextField(title: "工作年限", placeholder: "请输入工作年限", text: $draft.basicInfo.workYears)
            }
        }
    }
}

struct ResumeEducationEditor: View {
    @Binding var draft: ResumeDocument
    let isGenerating: Bool
    let canGenerate: Bool
    let disabledReason: String
    let onGenerate: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: JarvisSpacing.itemGap) {
            ForEach($draft.education) { $item in
                VStack(alignment: .leading, spacing: JarvisSpacing.itemGap) {
                    ResumeItemHeader(title: "教育经历", onDelete: { deleteEducation(id: item.id) })
                    ResumeTextField(title: "学校", placeholder: "请输入学校", text: $item.school)
                    HStack(spacing: JarvisSpacing.controlGap) {
                        ResumeTextField(title: "学历", placeholder: "请输入学历", text: $item.degree)
                        ResumeTextField(title: "专业", placeholder: "请输入专业", text: $item.major)
                    }
                    ResumeTextField(title: "时间", placeholder: "请输入时间", text: $item.period)
                }
                .padding(JarvisSpacing.rowInset)
            }

            HStack(spacing: JarvisSpacing.controlGap) {
                Button {
                    draft.education.append(.blank)
                } label: {
                    Label("添加教育经历", systemImage: "plus")
                }
                .buttonStyle(ResumeAddButtonStyle())

                ResumeAIGenerateButton(
                    isGenerating: isGenerating,
                    isEnabled: canGenerate,
                    disabledReason: disabledReason,
                    title: "教育经历",
                    action: onGenerate
                )
            }
        }
    }

    private func deleteEducation(id: UUID) {
        draft.education.removeAll { $0.id == id }
    }
}

struct ResumeExperienceEditor: View {
    @Binding var draft: ResumeDocument
    let isGenerating: Bool
    let canGenerate: Bool
    let disabledReason: String
    let onGenerate: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: JarvisSpacing.itemGap) {
            ForEach($draft.experience) { $item in
                VStack(alignment: .leading, spacing: JarvisSpacing.itemGap) {
                    ResumeItemHeader(title: "工作经历", onDelete: { deleteExperience(id: item.id) })
                    HStack(spacing: JarvisSpacing.controlGap) {
                        ResumeTextField(title: "公司", placeholder: "请输入公司", text: $item.company)
                        ResumeTextField(title: "职位", placeholder: "请输入职位", text: $item.role)
                    }
                    ResumeTextField(title: "时间", placeholder: "请输入时间", text: $item.period)
                }
                .padding(JarvisSpacing.rowInset)
            }

            HStack(spacing: JarvisSpacing.controlGap) {
                Button {
                    draft.experience.append(.blank)
                } label: {
                    Label("添加工作经历", systemImage: "plus")
                }
                .buttonStyle(ResumeAddButtonStyle())

                ResumeAIGenerateButton(
                    isGenerating: isGenerating,
                    isEnabled: canGenerate,
                    disabledReason: disabledReason,
                    title: "工作经历",
                    action: onGenerate
                )
            }
        }
    }

    private func deleteExperience(id: UUID) {
        draft.experience.removeAll { $0.id == id }
    }
}

struct ResumeSkillsEditor: View {
    @Binding var draft: ResumeDocument
    let isGenerating: Bool
    let canGenerate: Bool
    let disabledReason: String
    let onGenerate: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: JarvisSpacing.itemGap) {
            ForEach(draft.skills.indices, id: \.self) { index in
                HStack(spacing: JarvisSpacing.controlGap) {
                    ResumeTextField(title: "技能", placeholder: "请输入技能", text: skillBinding(index: index))
                    Button {
                        guard draft.skills.indices.contains(index) else { return }
                        draft.skills.remove(at: index)
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.red.opacity(0.78))
                    }
                    .buttonStyle(JarvisContentPlainButtonStyle())
                    .padding(.top, JarvisSpacing.cardInset)
                }
            }

            HStack(spacing: JarvisSpacing.controlGap) {
                Button {
                    draft.skills.append("")
                } label: {
                    Label("添加技能", systemImage: "plus")
                }
                .buttonStyle(ResumeAddButtonStyle())

                ResumeAIGenerateButton(
                    isGenerating: isGenerating,
                    isEnabled: canGenerate,
                    disabledReason: disabledReason,
                    title: "掌握技能",
                    itemCount: ResumeAIService.skillBatchSize,
                    action: onGenerate
                )
            }
        }
    }

    private func skillBinding(index: Int) -> Binding<String> {
        Binding(
            get: { draft.skills.indices.contains(index) ? draft.skills[index] : "" },
            set: { newValue in
                guard draft.skills.indices.contains(index) else { return }
                draft.skills[index] = newValue
            }
        )
    }
}

struct ResumeProjectsEditor: View {
    @Binding var draft: ResumeDocument
    let isGenerating: Bool
    let canGenerate: Bool
    let disabledReason: String
    let onGenerate: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: JarvisSpacing.itemGap) {
            ForEach($draft.projects) { $project in
                VStack(alignment: .leading, spacing: JarvisSpacing.itemGap) {
                    ResumeItemHeader(title: "项目经历", onDelete: { deleteProject(id: project.id) })
                    HStack(spacing: JarvisSpacing.controlGap) {
                        ResumeTextField(title: "真实项目名称", placeholder: "请输入真实项目名称", text: $project.name)
                        ResumeTextField(title: "时间", placeholder: "请输入时间", text: $project.period)
                    }
                    ResumeTextEditor(title: "项目简介", placeholder: "请输入项目简介，约80字", text: $project.summary)
                    ResumeBulletEditor(title: "项目要点", bullets: $project.bullets)
                }
                .padding(JarvisSpacing.rowInset)
            }

            HStack(spacing: JarvisSpacing.controlGap) {
                Button {
                    draft.projects.append(.blank)
                } label: {
                    Label("添加项目经历", systemImage: "plus")
                }
                .buttonStyle(ResumeAddButtonStyle())

                ResumeAIGenerateButton(
                    isGenerating: isGenerating,
                    isEnabled: canGenerate,
                    disabledReason: disabledReason,
                    title: "项目经历",
                    action: onGenerate
                )
            }
        }
    }

    private func deleteProject(id: UUID) {
        draft.projects.removeAll { $0.id == id }
    }
}

private struct ResumeBulletEditor: View {
    let title: String
    @Binding var bullets: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: JarvisSpacing.controlGap) {
            Text(title)
                .font(JarvisTypography.captionEmphasis)
                .foregroundStyle(Color.jarvisTextSecondary)

            ForEach(bullets.indices, id: \.self) { index in
                HStack(alignment: .top, spacing: JarvisSpacing.controlGap) {
                    ResumeTextField(
                        title: "要点 \(index + 1)",
                        placeholder: "请输入\(title)",
                        text: bulletBinding(index: index)
                    )
                    Button {
                        guard bullets.indices.contains(index) else { return }
                        bullets.remove(at: index)
                    } label: {
                        Image(systemName: "trash")
                            .foregroundStyle(.red.opacity(0.70))
                    }
                    .buttonStyle(JarvisContentPlainButtonStyle())
                    .padding(.top, JarvisSpacing.cardInset)
                }
            }

            Button {
                bullets.append("")
            } label: {
                Label("添加要点", systemImage: "plus")
                    .font(JarvisTypography.control)
            }
            .buttonStyle(JarvisContentPlainButtonStyle())
            .foregroundStyle(Color.jarvisAccent)
        }
    }

    private func bulletBinding(index: Int) -> Binding<String> {
        Binding(
            get: { bullets.indices.contains(index) ? bullets[index] : "" },
            set: { newValue in
                guard bullets.indices.contains(index) else { return }
                bullets[index] = newValue
            }
        )
    }
}

private struct ResumeItemHeader: View {
    let title: String
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: JarvisSpacing.controlGap) {
            Text(title)
                .font(JarvisTypography.controlEmphasis)
                .lineLimit(1)
            Spacer(minLength: 0)
            Button(action: onDelete) {
                Image(systemName: "trash")
                    .foregroundStyle(.red.opacity(0.78))
            }
            .buttonStyle(JarvisContentPlainButtonStyle())
        }
    }
}

private struct ResumeTextField: View {
    let title: String
    let placeholder: String
    @Binding var text: String

    var body: some View {
        VStack(alignment: .leading, spacing: JarvisSpacing.textGap) {
            Text(title)
                .font(JarvisTypography.captionEmphasis)
                .foregroundStyle(Color.jarvisTextSecondary)
            TextField(placeholder, text: $text)
                .textFieldStyle(.roundedBorder)
                .font(JarvisTypography.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ResumeTextEditor: View {
    let title: String
    let placeholder: String
    @Binding var text: String

    var body: some View {
        VStack(alignment: .leading, spacing: JarvisSpacing.textGap) {
            Text(title)
                .font(JarvisTypography.captionEmphasis)
                .foregroundStyle(Color.jarvisTextSecondary)
            TextField(placeholder, text: limitedTextBinding, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .font(JarvisTypography.secondary)
                .lineLimit(3 ... 4)
                .frame(minHeight: 64, alignment: .top)
        }
    }

    private var limitedTextBinding: Binding<String> {
        Binding(
            get: { text },
            set: { text = String($0.prefix(120)) }
        )
    }
}
