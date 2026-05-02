const std = @import("std");

pub const Preset = struct {
    name: []const u8,
    desc: []const u8,
    mcps: []const []const u8,
};

pub const PRESETS = [_]Preset{
    .{ .name = "no-key", .desc = "Best no-key core", .mcps = &.{ "duckduckgo-search", "fetch", "filesystem", "memory", "git-mcp", "git", "sequential_thinking", "wikipedia", "time", "markitdown", "context7", "playwright" } },
    .{ .name = "research", .desc = "No-key web/GitHub research", .mcps = &.{ "duckduckgo-search", "fetch", "wikipedia", "markitdown", "context7", "playwright", "git", "git-mcp", "time" } },
    .{ .name = "coding", .desc = "Agentic coding/docs/browser", .mcps = &.{ "filesystem", "git-mcp", "git", "sequential_thinking", "context7", "playwright", "chrome-devtools", "serena" } },
    .{ .name = "business", .desc = "Business ops + local analytics", .mcps = &.{ "duckduckgo-search", "fetch", "wikipedia", "markitdown", "filesystem", "memory", "sqlite", "time" } },
    .{ .name = "infra", .desc = "Infra/containers/K8s/IaC", .mcps = &.{ "docker", "kubectl", "terraform", "filesystem", "git-mcp", "semgrep-mcp", "trivy-mcp", "gitleaks-mcp" } },
    .{ .name = "re-safe", .desc = "Local RE without docker/sudo", .mcps = &.{ "pyghidra", "ReVa", "r2pipe-mcp", "ghidra-mcp-http", "checksec-mcp", "angr", "gdb-mcp" } },
    .{ .name = "recon", .desc = "Reconnaissance", .mcps = &.{ "nmap-mcp", "zoomeye-mcp", "dnstwist-mcp", "waybackurls-mcp", "whatweb-mcp", "maigret-mcp", "externalattacker-mcp", "pd-tools-mcp" } },
    .{ .name = "web", .desc = "Web app testing", .mcps = &.{ "ffuf-mcp", "nuclei-mcp", "sqlmap-mcp", "nikto-mcp", "externalattacker-mcp", "turnstile-solver" } },
    .{ .name = "exploit", .desc = "Exploitation", .mcps = &.{ "searchsploit-mcp", "pwntools-mcp", "ropgadget-mcp", "pentest-host-mcp", "metasploit-mcp" } },
    .{ .name = "re", .desc = "Reverse engineering", .mcps = &.{ "radare2-mcp", "r2pipe-mcp", "ghidra-mcp", "capa-mcp", "binwalk-mcp", "yara-mcp", "gdb-mcp", "angr-mcp", "checksec-mcp", "pyghidra", "ReVa" } },
    .{ .name = "mobile", .desc = "Mobile security", .mcps = &.{ "android-re-mcp", "frida-mcp" } },
    .{ .name = "proxy", .desc = "HTTP interception", .mcps = &.{ "caido-mcp", "burp-mcp" } },
    .{ .name = "network", .desc = "Network analysis", .mcps = &.{ "nmap-mcp", "masscan-mcp", "wireshark-mcp" } },
    .{ .name = "osint", .desc = "OSINT + intel", .mcps = &.{ "zoomeye-mcp", "maigret-mcp", "otx-mcp", "dnstwist-mcp" } },
    .{ .name = "fuzz", .desc = "Fuzzing", .mcps = &.{ "dharma-mcp", "boofuzz-mcp", "go-fuzzer-mcp", "go-analyzer-mcp" } },
    .{ .name = "web3", .desc = "Blockchain", .mcps = &.{ "medusa-mcp", "solazy-mcp" } },
    .{ .name = "forensic", .desc = "Forensics", .mcps = &.{ "volatility-mcp", "wireshark-mcp" } },
    .{ .name = "devsec", .desc = "DevSecOps", .mcps = &.{ "semgrep-mcp", "trivy-mcp", "gitleaks-mcp" } },
    .{ .name = "crack", .desc = "Password cracking", .mcps = &.{ "hashcat-mcp", "sec-hashcat-hub" } },
};

pub fn find(name: []const u8) ?Preset {
    for (PRESETS) |p| if (std.mem.eql(u8, p.name, name)) return p;
    return null;
}

pub fn sortedNames(allocator: std.mem.Allocator) ![][]const u8 {
    var list = try allocator.alloc([]const u8, PRESETS.len);
    for (PRESETS, 0..) |p, i| list[i] = p.name;
    std.mem.sort([]const u8, list, {}, lessThan);
    return list;
}

fn lessThan(_: void, a: []const u8, b: []const u8) bool {
    return std.mem.order(u8, a, b) == .lt;
}
