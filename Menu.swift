// Copyright © 2026 @EianLu. All rights reserved. See LICENSE.md.
import AppKit
import ServiceManagement

protocol LoginService {
    var status: SMAppService.Status { get }
    func register() throws
    func unregister() throws
}
extension SMAppService: LoginService {}

extension App {
    @objc func clicked() {
        let e = NSApp.currentEvent
        guard e?.type == .rightMouseUp || e?.modifierFlags.contains(.control) == true else { return summon() }
        guard let button = item?.button, let window = button.window else { return }
        let frame = window.convertToScreen(button.convert(button.bounds, to: nil))
        showMenu(at: NSPoint(x: frame.minX, y: frame.minY), status: true)
    }

    /// 菜单栏和车、角色共用
    func showMenu(at point: NSPoint, status: Bool = false) {
        guard activeMenu == nil, !quitting else { return }
        let menu = makeMenu(status: status, login: status ? SMAppService.mainApp.status : .notRegistered)
        activeMenu = menu

        defer { activeMenu = nil }
        menu.popUp(positioning: nil, at: point, in: nil)
    }

    func makeMenu(status: Bool, login: SMAppService.Status) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        @discardableResult func add(_ text: String, _ action: Selector, key: String = "") -> NSMenuItem {
            let shortcut = unavailableKeys.contains(key) ? "" : key
            let entry = menu.addItem(withTitle: text, action: action, keyEquivalent: shortcut)
            entry.target = self
            if !shortcut.isEmpty { entry.keyEquivalentModifierMask = [.control, .option] }
            return entry
        }

        if status { add(L("summon"), #selector(summon), key: "p") }
        if stage.mode != .hidden { add(L("dismiss"), #selector(dismiss)) }
        menu.addItem(.separator())
        add(L("previous"), #selector(previous))
        add(L("playPause"), #selector(playPause))
        add(L("next"), #selector(next))
        menu.addItem(.separator())
        if appearance.people.count > 1 {
            menu.addItem(.sectionHeader(title: L("characters")))
            for t in appearance.people {
                let entry = menu.addItem(withTitle: t.name, action: nil, keyEquivalent: "")
                entry.state = t.id == appearance.theme ? .on : .off
                entry.isEnabled = false
            }
            menu.addItem(.separator())
        }
        add(L("festival"), #selector(toggleFestival)).state = appearance.festival ? .on : .off
        if status {
            menu.addItem(.separator())
            add(L("refresh"), #selector(refresh)).isEnabled = !library.reading
            add(L("clearArt"), #selector(clearArt))
            add(L("audioSettings"), #selector(audioSettings)).toolTip = L("audioSettingsTip")
            let entry = add(L("login"), #selector(toggleLogin))
            switch login {
            case .enabled: entry.state = .on
            case .requiresApproval: entry.state = .mixed; entry.toolTip = L("loginTip")
            default: entry.state = .off
            }
        }
        menu.addItem(.separator())
        add(L("about"), #selector(about))
        add(L("quit"), #selector(quit), key: "q")
        return menu
    }

    @objc func clearArt() { library.clearArt() }

    @objc func toggleFestival() {
        guard !quitting else { return }
        appearance.festival.toggle()
        stage.setFestival(appearance.festival, switched: true)
    }

    @objc private func about() {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        let intro = NSAttributedString(string: L("aboutIntro"),
            attributes: [.font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
                         .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: style])
        NSApp.activate()
        let copyright = Bundle.main.object(forInfoDictionaryKey: "NSHumanReadableCopyright") as? String ?? ""
        NSApp.orderFrontStandardAboutPanel(options: [.version: "", .credits: intro,
                                                    .init(rawValue: "Copyright"): copyright])
    }

    @objc private func toggleLogin() {
        updateLogin(SMAppService.mainApp, settings: SMAppService.openSystemSettingsLoginItems)
    }

    func updateLogin(_ service: LoginService, settings: () -> Void) {
        do {
            switch service.status {
            case .enabled: try service.unregister()
            case .requiresApproval: settings()
            default:
                try service.register()
                if service.status == .requiresApproval { settings() }
            }
        } catch {
            notes.show("loginFailed", "login", .menu)
            if !shown { summon() }
        }
    }
}
