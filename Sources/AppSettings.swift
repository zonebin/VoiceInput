import Foundation

final class AppSettings {
    static let shared = AppSettings()

    private let defaults = UserDefaults.standard

    // Keys
    private let kLanguage = "VILanguage"
    private let kLLMEnabled = "VILLMEnabled"
    private let kAPIBaseURL = "VIAPITtnBaseURL"
    private let kAPIKey = "VIAPIKey"
    private let kModel = "VIModel"

    private init() {
        // Register defaults
        defaults.register(defaults: [
            kLanguage: "zh-CN",
            kLLMEnabled: false,
            kAPIBaseURL: "",
            kAPIKey: "",
            kModel: "",
        ])
    }

    // MARK: - Language
    var language: String {
        get { defaults.string(forKey: kLanguage) ?? "zh-CN" }
        set { defaults.set(newValue, forKey: kLanguage) }
    }

    // MARK: - LLM
    var llmEnabled: Bool {
        get { defaults.bool(forKey: kLLMEnabled) }
        set { defaults.set(newValue, forKey: kLLMEnabled) }
    }

    var apiBaseURL: String {
        get { defaults.string(forKey: kAPIBaseURL) ?? "" }
        set { defaults.set(newValue, forKey: kAPIBaseURL) }
    }

    var apiKey: String {
        get { defaults.string(forKey: kAPIKey) ?? "" }
        set { defaults.set(newValue, forKey: kAPIKey) }
    }

    var model: String {
        get { defaults.string(forKey: kModel) ?? "" }
        set { defaults.set(newValue, forKey: kModel) }
    }
}
