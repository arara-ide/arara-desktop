import Foundation

private typealias SpawnDisclaim = @convention(c) (UnsafeMutablePointer<posix_spawnattr_t?>, Int32) -> Int32
private typealias ResponsiblePid = @convention(c) (pid_t) -> pid_t

let desktopDisclaimFlag = "--disclaim"

private func systemSymbol<T>(_ name: String, as type: T.Type) -> T? {
    guard let handle = dlopen(nil, RTLD_NOW), let symbol = dlsym(handle, name) else { return nil }
    return unsafeBitCast(symbol, to: type)
}

func desktopResponsibility() -> String {
    guard let responsible = systemSymbol("responsibility_get_pid_responsible_for_pid", as: ResponsiblePid.self) else { return "unknown" }
    return responsible(getpid()) == getpid() ? "self" : "host"
}

func desktopLaunchArguments(_ arguments: [String], responsible: String = desktopResponsibility()) -> [String] {
    arguments.contains("--permissions") && responsible == "host" && !arguments.contains(desktopDisclaimFlag) ? arguments + [desktopDisclaimFlag] : arguments
}

func desktopDisclaimedArguments(_ arguments: [String]) -> [String] {
    guard let first = arguments.first else { return [] }
    return [first] + arguments.dropFirst().filter { $0 != desktopDisclaimFlag }
}

func desktopDisclaim(_ arguments: [String], executable: String) {
    guard arguments.dropFirst().contains(desktopDisclaimFlag), desktopResponsibility() != "self", let disclaim = systemSymbol("responsibility_spawnattrs_setdisclaim", as: SpawnDisclaim.self) else { return }
    var attributes: posix_spawnattr_t? = nil
    guard posix_spawnattr_init(&attributes) == 0 else { return }
    defer { posix_spawnattr_destroy(&attributes) }
    guard disclaim(&attributes, 1) == 0, posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETEXEC)) == 0 else { return }
    let pointers = desktopDisclaimedArguments(arguments).map { strdup($0) } + [nil]
    defer { pointers.forEach { free($0) } }
    var pid: pid_t = 0
    _ = posix_spawn(&pid, executable, nil, &attributes, pointers, environ)
}
