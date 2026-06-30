import Cocoa

/// Settings window controller for LLM configuration.
/// Contains API Base URL, API Key, Model inputs, and Test/Save buttons.
final class SettingsWindowController: NSWindowController {

    private var apiBaseURLField: NSTextField!
    private var apiKeyField: NSSecureTextField!
    private var modelField: NSTextField!
    private var testButton: NSButton!
    private var saveButton: NSButton!
    private var statusLabel: NSTextField!

    init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 280),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "LLM Settings"
        window.isReleasedWhenClosed = false
        window.center()

        super.init(window: window)

        setupUI()
        loadSettings()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - UI Setup

    private func setupUI() {
        guard let contentView = window?.contentView else { return }

        // API Base URL
        let baseURLLabel = NSTextField(labelWithString: "API Base URL:")
        baseURLLabel.alignment = .right
        baseURLLabel.font = .systemFont(ofSize: 13)
        apiBaseURLField = NSTextField(frame: .zero)
        apiBaseURLField.placeholderString = "https://api.openai.com"

        // API Key
        let apiKeyLabel = NSTextField(labelWithString: "API Key:")
        apiKeyLabel.alignment = .right
        apiKeyLabel.font = .systemFont(ofSize: 13)
        apiKeyField = NSSecureTextField(frame: .zero)
        apiKeyField.placeholderString = "sk-..."
        // Allow complete clearing — ensure the field can be fully emptied
        apiKeyField.allowsEditingTextAttributes = false
        apiKeyField.isBordered = true
        apiKeyField.bezelStyle = .roundedBezel

        // Model
        let modelLabel = NSTextField(labelWithString: "Model:")
        modelLabel.alignment = .right
        modelLabel.font = .systemFont(ofSize: 13)
        modelField = NSTextField(frame: .zero)
        modelField.placeholderString = "gpt-4o-mini"

        // Buttons
        testButton = NSButton(title: "Test", target: self, action: #selector(testConnection))
        testButton.bezelStyle = .rounded

        saveButton = NSButton(title: "Save", target: self, action: #selector(save))
        saveButton.bezelStyle = .rounded
        saveButton.keyEquivalent = "\r" // Return key

        let cancelButton = NSButton(title: "Cancel", target: self, action: #selector(cancel))
        cancelButton.bezelStyle = .rounded
        cancelButton.keyEquivalent = "\u{1b}" // Escape

        // Status label
        statusLabel = NSTextField(labelWithString: "")
        statusLabel.font = .systemFont(ofSize: 12)
        statusLabel.textColor = .secondaryLabelColor

        // Layout with Auto Layout
        let views: [String: Any] = [
            "baseURLLabel": baseURLLabel,
            "apiBaseURLField": apiBaseURLField as Any,
            "apiKeyLabel": apiKeyLabel,
            "apiKeyField": apiKeyField as Any,
            "modelLabel": modelLabel,
            "modelField": modelField as Any,
            "testButton": testButton as Any,
            "saveButton": saveButton as Any,
            "cancelButton": cancelButton,
            "statusLabel": statusLabel as Any,
        ]

        for (_, view) in views {
            (view as? NSView)?.translatesAutoresizingMaskIntoConstraints = false
            contentView.addSubview(view as! NSView)
        }

        NSLayoutConstraint.activate([
            // API Base URL row
            baseURLLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            baseURLLabel.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 24),
            baseURLLabel.widthAnchor.constraint(equalToConstant: 110),

            apiBaseURLField.leadingAnchor.constraint(equalTo: baseURLLabel.trailingAnchor, constant: 8),
            apiBaseURLField.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),
            apiBaseURLField.centerYAnchor.constraint(equalTo: baseURLLabel.centerYAnchor),

            // API Key row
            apiKeyLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            apiKeyLabel.topAnchor.constraint(equalTo: baseURLLabel.bottomAnchor, constant: 16),
            apiKeyLabel.widthAnchor.constraint(equalToConstant: 110),

            apiKeyField.leadingAnchor.constraint(equalTo: apiKeyLabel.trailingAnchor, constant: 8),
            apiKeyField.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),
            apiKeyField.centerYAnchor.constraint(equalTo: apiKeyLabel.centerYAnchor),

            // Model row
            modelLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            modelLabel.topAnchor.constraint(equalTo: apiKeyLabel.bottomAnchor, constant: 16),
            modelLabel.widthAnchor.constraint(equalToConstant: 110),

            modelField.leadingAnchor.constraint(equalTo: modelLabel.trailingAnchor, constant: 8),
            modelField.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),
            modelField.centerYAnchor.constraint(equalTo: modelLabel.centerYAnchor),

            // Status label
            statusLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            statusLabel.topAnchor.constraint(equalTo: modelField.bottomAnchor, constant: 16),

            // Buttons
            testButton.trailingAnchor.constraint(equalTo: saveButton.leadingAnchor, constant: -10),
            testButton.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -20),
            testButton.widthAnchor.constraint(equalToConstant: 80),

            saveButton.trailingAnchor.constraint(equalTo: cancelButton.leadingAnchor, constant: -10),
            saveButton.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -20),
            saveButton.widthAnchor.constraint(equalToConstant: 80),

            cancelButton.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),
            cancelButton.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -20),
            cancelButton.widthAnchor.constraint(equalToConstant: 80),
        ])
    }

    // MARK: - Load / Save

    private func loadSettings() {
        apiBaseURLField.stringValue = AppSettings.shared.apiBaseURL
        apiKeyField.stringValue = AppSettings.shared.apiKey
        modelField.stringValue = AppSettings.shared.model
    }

    @objc private func save() {
        AppSettings.shared.apiBaseURL = apiBaseURLField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        // Ensure API key can be fully cleared — directly take the raw string
        let keyVal = apiKeyField.stringValue
        AppSettings.shared.apiKey = keyVal
        AppSettings.shared.model = modelField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)

        statusLabel.stringValue = "✓ Settings saved"
        statusLabel.textColor = .systemGreen

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            self?.window?.close()
        }
    }

    @objc private func cancel() {
        window?.close()
    }

    @objc private func testConnection() {
        let baseURL = apiBaseURLField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let apiKey = apiKeyField.stringValue
        let model = modelField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !baseURL.isEmpty, !apiKey.isEmpty, !model.isEmpty else {
            statusLabel.stringValue = "⚠ Please fill in all fields"
            statusLabel.textColor = .systemOrange
            return
        }

        statusLabel.stringValue = "Testing…"
        statusLabel.textColor = .secondaryLabelColor
        testButton.isEnabled = false

        // Build a minimal test request
        var urlBase = baseURL
        if !urlBase.hasSuffix("/") { urlBase += "/" }
        guard let url = URL(string: urlBase + "v1/chat/completions") else {
            statusLabel.stringValue = "✗ Invalid URL"
            statusLabel.textColor = .systemRed
            testButton.isEnabled = true
            return
        }

        let body: [String: Any] = [
            "model": model,
            "messages": [["role": "user", "content": "Hi"]],
            "max_tokens": 5
        ]

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 10.0
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)

        URLSession.shared.dataTask(with: request) { [weak self] _, response, error in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.testButton.isEnabled = true

                if let error = error {
                    self.statusLabel.stringValue = "✗ Error: \(error.localizedDescription)"
                    self.statusLabel.textColor = .systemRed
                    return
                }

                if let httpResponse = response as? HTTPURLResponse {
                    if httpResponse.statusCode == 200 {
                        self.statusLabel.stringValue = "✓ Connection successful"
                        self.statusLabel.textColor = .systemGreen
                    } else {
                        self.statusLabel.stringValue = "✗ HTTP \(httpResponse.statusCode)"
                        self.statusLabel.textColor = .systemRed
                    }
                }
            }
        }.resume()
    }
}
