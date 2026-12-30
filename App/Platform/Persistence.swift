#if os(iOS)
import Foundation
import SwiftData
import Security

enum JarvisSchemaV1: VersionedSchema {
    static var versionIdentifier = Schema.Version(1, 0, 0)
    static var models: [any PersistentModel.Type] { [Snapshot.self] }

    @Model final class Snapshot {
        @Attribute(.unique) var key: String
        var contents: Data
        var savedAt: Date
        init(contents: Data) {
            self.key = "principal"
            self.contents = contents
            self.savedAt = Date()
        }
    }
}

enum JarvisMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [JarvisSchemaV1.self] }
    static var stages: [MigrationStage] { [] }  // Primeira versão física. Versões do conteúdo em WorkspaceCodec.
}

/// Estado pequeno e transacional. O arquivo nunca contém a chave, a imagem ou o PCM.
@MainActor final class DeviceRepository {
    private let context: ModelContext
    private let container: ModelContainer

    init(memoryOnly: Bool = false) throws {
        let schema = Schema(versionedSchema: JarvisSchemaV1.self)
        let config: ModelConfiguration
        if memoryOnly {
            config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        } else {
            let root = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                   appropriateFor: nil, create: true)
            var directory = root.appendingPathComponent("JarvisPrivate", isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                attributes: [.protectionKey: FileProtectionType.complete])
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try directory.setResourceValues(values)
            config = ModelConfiguration("Jarvis", schema: schema, url: directory.appendingPathComponent("Local.store"),
                                        allowsSave: true, cloudKitDatabase: .none)
        }
        let result = try ModelContainer(for: schema, migrationPlan: JarvisMigrationPlan.self, configurations: [config])
        container = result
        context = ModelContext(result)
        context.autosaveEnabled = false
    }

    private func snapshot() throws -> JarvisSchemaV1.Snapshot? {
        var descriptor = FetchDescriptor<JarvisSchemaV1.Snapshot>()
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    func read() throws -> Workspace {
        guard let value = try snapshot() else { return Workspace() }
        return try WorkspaceCodec.decode(value.contents)
    }

    func write(_ next: Workspace) throws {
        let data = try WorkspaceCodec.encode(next)
        do {
            if let row = try snapshot() {
                row.contents = data
                row.savedAt = Date()
            } else {
                context.insert(JarvisSchemaV1.Snapshot(contents: data))
            }
            try context.save()
        } catch {
            context.rollback()
            throw AssistantError.storage
        }
    }
}

struct KeyVault {
    private let service: String
    init(service: String = (Bundle.main.bundleIdentifier ?? "app.jarvis.local") + ".gemini") {
        self.service = service
    }
    private var base: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
         kSecAttrAccount as String: "byok", kSecAttrSynchronizable as String: false]
    }

    func read() throws -> String? {
        var query = base
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var value: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &value)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = value as? Data,
              let key = String(data: data, encoding: .utf8), !key.isEmpty else { throw AssistantError.storage }
        return key
    }

    /// Não remove a chave anterior antes de validar e atualizar a substituta.
    func save(_ key: String) throws {
        guard !key.isEmpty, key.count < 8192, !key.contains(where: { $0.isWhitespace || $0.isNewline })
        else { throw AssistantError.unauthorized }
        let values: [String: Any] = [
            kSecValueData as String: Data(key.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        var code = SecItemUpdate(base as CFDictionary, values as CFDictionary)
        if code == errSecItemNotFound {
            code = SecItemAdd(base.merging(values) { _, new in new } as CFDictionary, nil)
        }
        guard code == errSecSuccess, try read() == key else { throw AssistantError.storage }
    }

    func erase() throws {
        let result = SecItemDelete(base as CFDictionary)
        guard result == errSecSuccess || result == errSecItemNotFound else { throw AssistantError.storage }
    }
}
#endif
