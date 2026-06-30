import Foundation

/// LLM-based transcript refiner using OpenAI-compatible API.
/// Very conservatively fixes obvious speech recognition errors only.
final class LLMRefiner {

    var isConfigured: Bool {
        let settings = AppSettings.shared
        return !settings.apiBaseURL.isEmpty &&
               !settings.apiKey.isEmpty &&
               !settings.model.isEmpty
    }

    private let systemPrompt = """
    You are a speech recognition post-processor. Your job is to VERY conservatively fix obvious speech recognition errors in transcribed text.

    Rules:
    1. ONLY fix obvious recognition errors, such as:
       - Chinese homophone errors (same pronunciation, wrong character)
       - English technical terms incorrectly transcribed as Chinese (e.g. 配森→Python, 杰森→JSON, 艾皮艾→API, 瑞德→Redis, 瑞克特→React)
       - Punctuation errors that are clearly wrong
       - English words phonetically transcribed into Chinese should be converted back to the correct English term

    2. ABSOLUTELY DO NOT:
       - Rewrite, polish, or rephrase correct content
       - Add or delete content that looks correct
       - Change the meaning or tone of the text
       - Translate between languages
       - Add punctuation that wasn't implied by the speech

    3. If the input text looks correct, return it EXACTLY as-is.

    4. Return ONLY the corrected text, no explanations, no quotes, no markdown formatting.

    5. Preserve the original language (Chinese stays Chinese, English stays English, mixed stays mixed).
    """

    func refine(text: String, completion: @escaping (Result<String, Error>) -> Void) {
        guard isConfigured else {
            completion(.success(text))
            return
        }

        let settings = AppSettings.shared

        // Build URL — ensure trailing slash and proper endpoint
        var baseURL = settings.apiBaseURL
        if !baseURL.hasSuffix("/") {
            baseURL += "/"
        }
        let urlString = baseURL + "v1/chat/completions"

        guard let url = URL(string: urlString) else {
            completion(.failure(RefineError.invalidURL))
            return
        }

        // Build request body
        let requestBody: [String: Any] = [
            "model": settings.model,
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": text]
            ],
            "temperature": 0,
            "max_tokens": max(text.count * 2, 256)
        ]

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(settings.apiKey)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 15.0
        request.httpBody = try? JSONSerialization.data(withJSONObject: requestBody)

        URLSession.shared.dataTask(with: request) { data, response, error in
            if let error = error {
                completion(.failure(error))
                return
            }

            guard let data = data else {
                completion(.failure(RefineError.noData))
                return
            }

            // Parse OpenAI-compatible response
            if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let choices = json["choices"] as? [[String: Any]],
               let firstChoice = choices.first,
               let message = firstChoice["message"] as? [String: Any],
               let content = message["content"] as? String {
                let refined = content.trimmingCharacters(in: .whitespacesAndNewlines)
                // Strip surrounding quotes if the model added them
                var result = refined
                if (result.hasPrefix("\"") && result.hasSuffix("\"")) ||
                   (result.hasPrefix("'") && result.hasSuffix("'")) {
                    result = String(result.dropFirst().dropLast())
                }
                completion(.success(result))
            } else {
                // If parsing fails, return original
                completion(.success(text))
            }
        }.resume()
    }

    enum RefineError: Error {
        case invalidURL
        case noData
    }
}
