import SwiftUI
import Foundation

extension AssistantStore {
    func editTask(_ value: TodoItem, existing: Bool) {
        guard isEnabled(.createTask) else { notify(AssistantError.disabled.message, warning: true); return }
        let done = update { state in
            var task = value
            task.title = try ContentGuard.clean(value.title)
            try DevelopmentPlanner.validateChain(task, tasks: state.tasks)
            if let id = task.projectID, !state.projects.contains(where: { $0.id == id }) { throw AssistantError.missing }
            if existing {
                guard let i = state.tasks.firstIndex(where: { $0.id == task.id }) else { throw AssistantError.missing }
                let old = state.tasks[i].projectID
                if old != task.projectID && state.tasks.contains(where: { $0.spec?.dependsOn == task.id }) { throw AssistantError.prerequisites }
                if old != task.projectID { state.noteProject(old, "Etapa desvinculada: " + task.title) }
                state.tasks[i] = task
            } else {
                guard !state.tasks.contains(where: { $0.id == task.id }) else { throw AssistantError.conflict }
                state.tasks.append(task)
            }
            state.noteProject(task.projectID, (existing ? "Etapa atualizada: " : "Etapa criada: ") + task.title)
            state.record(Trace(tool: .createTask, result: .ok, approved: true))
        }
        if done {
            back()
            if screen == .home { show(.agenda, reset: true) }
            notify(existing ? "Tarefa atualizada." : "Tarefa criada.")
        }
    }

    func toggleTask(_ id: UUID) {
        guard isEnabled(.createTask) else { notify(AssistantError.disabled.message, warning: true); return }
        update { state in
            guard let i = state.tasks.firstIndex(where: { $0.id == id }) else { throw AssistantError.missing }
            if !state.tasks[i].done && !DevelopmentPlanner.ready(state.tasks[i], in: state.tasks) { throw AssistantError.prerequisites }
            if state.tasks[i].done && state.tasks.contains(where: { $0.done && $0.spec?.dependsOn == id }) { throw AssistantError.prerequisites }
            state.tasks[i].completed = state.tasks[i].done ? nil : Date()
            let item = state.tasks[i]
            state.noteProject(item.projectID, (item.done ? "Etapa concluída: " : "Etapa reaberta: ") + item.title)
            state.record(Trace(tool: .createTask, result: .ok, approved: true))
        }
    }

    func deleteTask(_ task: TodoItem) {
        ask("Excluir tarefa?", task.title, action: "Excluir", destructive: true) { [weak self] in
            guard let self else { return }
            if self.update({ state in
                if state.tasks.contains(where: { $0.spec?.dependsOn == task.id }) { throw AssistantError.prerequisites }
                state.tasks.removeAll { $0.id == task.id }
                state.noteProject(task.projectID, "Etapa removida")
            }) { self.back() }
        }
    }

    func saveProject(_ project: Project, existing: Bool) {
        guard isEnabled(.createProject) else { notify(AssistantError.disabled.message, warning: true); return }
        let saved = update { state in
            var copy = project
            copy.name = try ContentGuard.clean(copy.name, limit: 90)
            if !copy.goal.trimmed.isEmpty { copy.goal = try ContentGuard.clean(copy.goal, limit: 1500) }
            guard !state.projects.contains(where: { $0.id != copy.id && $0.name.normalizedPT == copy.name.normalizedPT }) else {
                throw AssistantError.conflict
            }
            if existing {
                guard let i = state.projects.firstIndex(where: { $0.id == copy.id }) else { throw AssistantError.missing }
                state.projects[i].name = copy.name
                state.projects[i].goal = copy.goal
                state.projects[i].status = copy.status
            } else {
                state.projects.append(copy)
            }
            state.noteProject(copy.id, existing ? "Projeto atualizado · " + copy.status.rawValue : "Projeto criado")
            state.record(Trace(tool: .createProject, result: .ok, approved: true))
        }
        if saved {
            back()
            if !existing { show(.project(project.id)) }
        }
    }

    func deleteProject(_ project: Project) {
        ask("Excluir projeto?", "O objetivo, as referências e as decisões serão removidos. As tarefas ficarão na agenda, sem vínculo com o projeto.",
            action: "Excluir projeto", destructive: true) { [weak self] in
            guard let self else { return }
            if self.update({ state in
                state.projects.removeAll { $0.id == project.id }
                for i in state.tasks.indices where state.tasks[i].projectID == project.id {
                    state.tasks[i].projectID = nil
                    state.tasks[i].spec?.dependsOn = nil
                }
            }) { self.show(.projects, reset: true) }
        }
    }
}
