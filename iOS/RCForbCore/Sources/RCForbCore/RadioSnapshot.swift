import Foundation

public struct RadioSnapshot: Equatable {
    public enum Access: String { case unknown, open, inUse, closed }
    public var access: Access = .unknown
    public var frequencyA: Int?
    public var frequencyB: Int?
    public var meterA: Double = 0
    public var meterALabel = ""
    public var meterB: Double = 0
    public var meterBLabel = ""
    public var radioName = ""
    public var driver = ""
    public var buttons: [String: Int] = [:]
    public var dropdowns: [String: String] = [:]
    public var choices: [String: [String]] = [:]
    public var statuses: [String: Bool] = [:]
    public var messages: [String: String] = [:]
    public struct SliderRange: Equatable { public let minimum:Double; public let maximum:Double; public let step:Double }
    public var ranges:[String:SliderRange] = [:]
    public var sliders: [String: Double] = [:]
    public var meters: [String: Double] = [:]
    public var txPermission = false
    public var pttGranted = false
    public var ready = false
    public init() {}

    private static func meter(_ raw: String) -> (Double, String) {
        let fields = raw.components(separatedBy: raw.contains(",") ? "," : "::")
        if raw.contains(",") {
            guard fields.count >= 2, let v = Double(fields[1]), v.isFinite else { return (0, "") }
            let maxValue = fields.count > 2 ? Double(fields[2]) ?? 255 : 255
            guard maxValue.isFinite, maxValue > 0 else { return (0, "") }
            return (min(19, max(0, v / maxValue * 19)), fields[0])
        }
        guard let raw = Double(fields[0]), raw.isFinite else { return (0, "") }
        let v = min(19, max(0, raw))
        let label = fields.count > 1 ? fields[1] : v <= 0 ? "" : v <= 9 ? "S\(Int(v))" : "S9+\(Int((v-9)*6))"
        return (v,label)
    }
    private static func names(_ value: String) -> [String] {
        value.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }
    public mutating func apply(_ raw: String) {
        if raw.hasPrefix("chat::") { ready = true; return }
        if raw.hasPrefix("radio::radio-open") || raw.hasPrefix("post::radio-open") { access = .open; return }
        if raw.hasPrefix("radio::radio-in-use") || raw.hasPrefix("post::radio-in-use") { access = .inUse; return }
        if raw.hasPrefix("radio::radio-closed") || raw.hasPrefix("post::radio-closed") { access = .closed; return }
        let fields = raw.components(separatedBy: "::")
        guard fields.count >= 2, fields[0] == "radio" || fields[0] == "post" else { return }
        let kind = fields[1].lowercased()
        let key = fields.count > 2 ? fields[2] : ""
        let value = fields.count > 3 ? fields[3] : ""
        switch kind {
        case "radio": radioName = key
        case "driver": driver = key
        case "frequency": frequencyA = Int(key).flatMap { $0 > 0 ? $0 : nil }
        case "frequencyb": frequencyB = Int(key).flatMap { $0 > 0 ? $0 : nil }
        case "smeter": (meterA,meterALabel) = Self.meter(fields.dropFirst(2).joined(separator:"::"))
        case "smeterb": (meterB,meterBLabel) = Self.meter(fields.dropFirst(2).joined(separator:"::"))
        case "buttons": for k in Self.names(key) where buttons[k] == nil { buttons[k] = 0 }
        case "button": if !key.isEmpty, let n = Int(value) { buttons[key] = n }
        case "dropdowns": for k in Self.names(key) where dropdowns[k] == nil { dropdowns[k] = "" }
        case "dropdown": if !key.isEmpty { dropdowns[key] = value }
        case "list": if !key.isEmpty { choices[key] = Self.names(value) }
        case "sliders": for k in Self.names(key) where sliders[k] == nil { sliders[k] = 0 }
        case "slider": if let n = Double(value), n.isFinite, !key.isEmpty { sliders[key] = n }
        case "range":
            let parts=value.split(separator:",")
            if parts.count>=3,let lo=Double(parts[0]),let hi=Double(parts[1]),let step=Double(parts[2]),lo.isFinite,hi.isFinite,step.isFinite,hi>lo,step>0,hi-lo<1e9 { ranges[key]=SliderRange(minimum:lo,maximum:hi,step:step) }
        case "meters": for k in Self.names(key) where meters[k] == nil { meters[k] = 0 }
        case "meter": if let n = Double(value), n.isFinite, !key.isEmpty { meters[key] = n }
        case "statuses": for k in Self.names(key) where statuses[k] == nil { statuses[k] = false }
        case "status": if !key.isEmpty { statuses[key] = value == "1" || value.lowercased() == "true" }
        case "messages": for k in Self.names(key) where messages[k] == nil { messages[k] = "" }
        case "message": if !key.isEmpty { messages[key] = value }
        case "state-posted": ready = true
        case "tx-enabled": txPermission = true
        case "tx-disabled": txPermission = false; pttGranted = false
        default: break
        }
    }
    public mutating func applyControl(_ byte: UInt8) {
        if byte == 3 { pttGranted = true }
        if byte == 6 || byte == 254 { pttGranted = false }
    }
    public var canTune: Bool { ready && access == .open && !pttGranted && (buttons["TX"] ?? 0) == 0 && (buttons["TXd"] ?? 0) == 0 }
    public func frequencyCommand(_ hz: Int, vfoB: Bool) -> String? {
        guard canTune, (1...Int(Int32.max)).contains(hz),
              vfoB ? frequencyB != nil : frequencyA != nil else { return nil }
        return "radio::" + (vfoB ? "frequencyb" : "frequency") + "::" + String(hz)
    }
    public func dropdownCommand(_ name: String, value: String) -> String? {
        // Scope this stage to receive/tuning controls. Never expose TX-related menus.
        let allowed = ["mode","filter","filter a","filter b","mode a","mode b","filtera","filterb","modea","modeb","bandwidth","bw"]
        guard canTune, allowed.contains(name.lowercased()), dropdowns[name] != nil,
              choices[name]?.contains(value) == true,
              !value.isEmpty, value.utf8.count <= 128,
              !value.contains("::"), !value.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { return nil }
        return "radio::dropdown::" + name + "::" + value
    }

    public func buttonCommand(_ name:String)->String? {
        let allowed=["NB","NR","ANF","MNF","AGC","Lock","PB Clr","RIT"]
        guard canTune,allowed.contains(name),let value=buttons[name] else{return nil}
        return "radio::button::"+name+"::"+(value==0 ? "1":"0")
    }
    public func sliderCommand(_ name:String,value:Double)->String? {
        let allowed=["AF","RF","AF Gain","RF Gain","SQL","Squelch","NB","NR","AGC","Volume"]
        guard canTune,allowed.contains(name),sliders[name] != nil,let r=ranges[name],value.isFinite,value>=r.minimum,value<=r.maximum else{return nil}
        let quantized=min(r.maximum,max(r.minimum,r.minimum+((value-r.minimum)/r.step).rounded()*r.step))
        return "radio::slider::"+name+"::"+String(quantized)
    }
}
