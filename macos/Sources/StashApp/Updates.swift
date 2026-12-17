import Foundation
import StashCore

/// Frågar GitHub efter releaserna, bara när knappen trycks, aldrig av sig själv. Vad svaret
/// betyder avgör `UpdateCheck` i StashCore. Som Windows `Updates`.
final class Updates: ObservableObject {
    enum State: Equatable {
        case idle
        case checking
        case done(UpdateCheck.Answer)
    }

    static let releasesPage = URL(string: "https://github.com/owlh-tech/owlhtuck/releases")!
    static let licence = URL(string: "https://github.com/owlh-tech/owlhtuck/blob/main/LICENSE")!
    // Offentligt, så ingen token. 50 räcker långt bakåt förbi en rad taggar som bara är Windows.
    private static let api = URL(string: "https://api.github.com/repos/owlh-tech/owlhtuck/releases?per_page=50")!

    /// Versionen i bundlen (scripts/build-app.sh). Körd från repot finns ingen.
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String

    @Published private(set) var state: State = .idle

    func check() {
        guard state != .checking else { return }       // en i taget; ett andra tryck väntar på det första
        state = .checking
        var req = URLRequest(url: Self.api, timeoutInterval: 15)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        req.setValue("OwlhTuck/\(Self.version ?? "dev")", forHTTPHeaderField: "User-Agent")
        req.cachePolicy = .reloadIgnoringLocalCacheData
        URLSession.shared.dataTask(with: req) { data, response, error in
            let answer: UpdateCheck.Answer
            let http = (response as? HTTPURLResponse)?.statusCode ?? 0
            if let error {
                NSLog("[updates] could not check: \(error.localizedDescription)")
                answer = .failed("Ingen kontakt med GitHub")
            } else if http != 200 {
                NSLog("[updates] GitHub answered \(http)")
                answer = .failed("GitHub svarade \(http)")
            } else {
                answer = UpdateCheck.answer(data ?? Data(), running: Self.version)
                NSLog("[updates] running \(Self.version ?? "local") answer \(answer)")
            }
            DispatchQueue.main.async { self.state = .done(answer) }
        }.resume()
    }
}
