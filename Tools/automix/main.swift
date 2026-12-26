import Foundation

// automix features HOME PAIRS OUT      every bar line of both songs of each pair, as features
func load(_ home: String, _ id: String) -> TrackAnalysis? {
    (try? Data(contentsOf: URL(fileURLWithPath: "\(home)/Analysis/\(id).json"))).flatMap { try? JSONDecoder().decode(TrackAnalysis.self, from: $0) }
}

let arguments = CommandLine.arguments
switch arguments.count > 1 ? arguments[1] : "" {
case "features":
    let home = arguments[2]
    var out: [[String: Any]] = []
    for line in try String(contentsOfFile: arguments[3], encoding: .utf8).split(separator: "\n") {
        let fields = line.split(separator: "\t").map(String.init)
        guard let x = load(home, fields[1]), let y = load(home, fields[2]) else { print("no analysis:", line); continue }
        let a = AutoMixer.Bars(x), b = AutoMixer.Bars(y)
        guard a.count >= 8, b.count >= 8 else { print("too few bars:", line); continue }
        var pair: [Double] = []
        let match = AutoMixer.Match(a, b)
        for i in 0 ..< a.count { for j in 0 ..< b.count { pair += AutoMixer.together(a, i, b, j, match).map { ($0 * 1000).rounded() / 1000 } } }
        out.append(["a": fields[1], "b": fields[2], "timeA": a.time, "timeB": b.time, "bpmA": x.bpm, "bpmB": y.bpm,
                    "sideA": (0 ..< a.count).map { AutoMixer.sideA(a, $0) }, "sideB": (0 ..< b.count).map { AutoMixer.sideB(b, $0) }, "pair": pair])
    }
    try JSONSerialization.data(withJSONObject: out).write(to: URL(fileURLWithPath: arguments[4]))
    print(out.count, "pairs,", AutoMixer.names.count, "features")
case "plan":
    // automix plan HOME PAIRS [--stems]   one JSON plan list per pair
    var out: [[String: Any]] = []
    for line in try String(contentsOfFile: arguments[3], encoding: .utf8).split(separator: "\n") {
        let fields = line.split(separator: "\t").map(String.init)
        guard let x = load(arguments[2], fields[1]), let y = load(arguments[2], fields[2]) else { continue }
        let started = Date()
        let plans = AutoMixer.plans(from: x, to: y, stems: arguments.contains("--stems"))
        let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(plans))
        out.append(["group": fields[0], "a": fields[1], "b": fields[2], "plans": encoded, "ms": Date().timeIntervalSince(started) * 1000])
    }
    FileHandle.standardOutput.write(try JSONSerialization.data(withJSONObject: out))
case "match":
    // automix match HOME PAIRS     the strongest passage match of each pair
    for line in try String(contentsOfFile: arguments[3], encoding: .utf8).split(separator: "\n") {
        let fields = line.split(separator: "\t").map(String.init)
        guard let x = load(arguments[2], fields[1]), let y = load(arguments[2], fields[2]) else { continue }
        let a = AutoMixer.Bars(x), b = AutoMixer.Bars(y)
        guard a.count > 12, b.count > 12, let best = AutoMixer.strongestMatch(a, b, AutoMixer.Match(a, b)) else { print(fields[0], fields[1], fields[2], 0); continue }
        print(fields[0], fields[1], fields[2], String(format: "%.2f %.1f %.1f", best.score, a.time[best.barA], b.time[best.barB]))
    }
default:
    print("automix features HOME PAIRS OUT")
}
