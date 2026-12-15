import Foundation
import TeclaKit

struct BladeMemory {
    let folder: URL

    private func file(_ productID: Int) -> URL {
        folder.appendingPathComponent(String(format: "integrado-%04x.json", productID))
    }

    private struct Record: Codable {
        let effect, brightness, speed: Int
        let random: Bool
        let color: String
        let perKey: [String]
    }

    func load(productID: Int) -> BladeLighting? {
        guard let model = BladeCatalog.model(productID: productID),
              let data = try? Data(contentsOf: file(productID)),
              let r = try? JSONDecoder().decode(Record.self, from: data),
              let effect = BladeEffect(rawValue: r.effect), model.effects.contains(effect),
              (0...100).contains(r.brightness), (0...2).contains(r.speed),
              let color = BridgeCommands.color(r.color), r.perKey.count == 96 else { return nil }
        let colors = r.perKey.compactMap(BridgeCommands.color)
        guard colors.count == 96 else { return nil }
        return BladeLighting(effect: effect, brightness: r.brightness, speed: r.speed,
                             color: color, random: r.random, perKey: colors)
    }

    @MainActor
    func save(_ d: BladeLighting, productID: Int) throws {
        let r = Record(effect: d.effect.rawValue, brightness: d.brightness, speed: d.speed,
                       random: d.random, color: BridgeState.hex(d.color),
                       perKey: d.perKey.map { BridgeState.hex($0) })
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(r).write(to: file(productID), options: .atomic)
    }
}
