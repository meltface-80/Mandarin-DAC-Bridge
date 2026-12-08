// LinuxInstallerTests.cs — the Linux installer (tools/linux/install.sh) and its uninstaller: which build
// it takes for the processor, the systemd service it writes, and that the two agree on what is installed
// where. The script's own functions are run, taken from it as it is; nothing is installed here. The
// download and the checksum check are InstallerTests', with the Mac's. A whole install, under systemd, was
// tried by hand (dev/design/install.md, "Linux").
using System.Diagnostics;
using System.Text.RegularExpressions;
using Xunit;

namespace MandarinDacBridge.Tests;

public class LinuxInstallerTests
{
    private static string Script(string name) =>
        File.ReadAllText(Path.Combine(ComposeTests.RepoRoot(), "tools", "linux", name)).ReplaceLineEndings("\n");

    // A function of install.sh, run with these arguments: what it printed.
    private static string Run(string function, params string[] args)
    {
        var body = Regex.Match(Script("install.sh"), $@"^{function}\(\) \{{.*?^\}}", RegexOptions.Multiline | RegexOptions.Singleline).Value;
        Assert.NotEqual("", body);
        var psi = new ProcessStartInfo("bash") { RedirectStandardOutput = true, UseShellExecute = false };
        foreach (var a in (string[])["-c", "OWNER_REPO=owner/repo\n" + body + $"\n{function} \"$@\"", "bash", .. args]) psi.ArgumentList.Add(a);
        using var p = Process.Start(psi)!;
        var o = p.StandardOutput.ReadToEnd();
        p.WaitForExit();
        Assert.Equal(0, p.ExitCode);
        return o;
    }

    private static string Value(string script, string name) =>
        Regex.Match(script, $@"^{name}=""([^""]*)""", RegexOptions.Multiline).Groups[1].Value;

    [Theory]
    [InlineData("x86_64", "linux-x64")]
    [InlineData("amd64", "linux-x64")]
    [InlineData("aarch64", "linux-arm64")]
    [InlineData("arm64", "linux-arm64")]
    [InlineData("armv7l", "")]     // a 32-bit Raspberry Pi OS: no build, said plainly
    [InlineData("i686", "")]
    public void TheBuild_IsTheOneForThisProcessor(string machine, string rid)
    {
        if (OperatingSystem.IsWindows()) return;   // a bash script: the Linux and macOS runs check it
        Assert.Equal(rid, Run("rid_for", machine));
    }

    // The release builds the installer can take are the ones release.yml makes.
    [Fact]
    public void EveryBuildItTakes_IsOneTheReleaseMakes()
    {
        var release = File.ReadAllText(Path.Combine(ComposeTests.RepoRoot(), ".github", "workflows", "release.yml"));
        foreach (var rid in new[] { "linux-x64", "linux-arm64" })
        {
            Assert.Contains($"rid: {rid} }}", release, StringComparison.Ordinal);
            Assert.Contains(rid, Script("install.sh"), StringComparison.Ordinal);
        }
    }

    [Fact]
    public void TheService_RunsTheBridge_AtBoot_KeepingItsSettingsInItsDataFolder()
    {
        if (OperatingSystem.IsWindows()) return;
        var unit = Run("unit_file", "/opt/mandarin-dac-bridge/mandarin-dac-bridge", "/opt/mandarin-dac-bridge", "/var/lib/mandarin-dac-bridge");
        Assert.Contains("ExecStart=/opt/mandarin-dac-bridge/mandarin-dac-bridge\n", unit, StringComparison.Ordinal);
        Assert.Contains("Environment=DATA_DIR=/var/lib/mandarin-dac-bridge\n", unit, StringComparison.Ordinal);
        Assert.Contains("Environment=PORT=55500\n", unit, StringComparison.Ordinal);      // CLAUDE.md: port 55500
        Assert.Contains("Restart=always\n", unit, StringComparison.Ordinal);
        Assert.Contains("After=network-online.target sound.target\n", unit, StringComparison.Ordinal);
        Assert.Contains("WantedBy=multi-user.target\n", unit, StringComparison.Ordinal);
        Assert.DoesNotContain("User=", unit, StringComparison.Ordinal);                     // root: the owner's decision
    }

    // What the uninstaller removes is what the installer put there, and nothing else.
    [Fact]
    public void TheUninstaller_RemovesWhatTheInstallerInstalled()
    {
        var install = Script("install.sh");
        var uninstall = Script("uninstall.sh");
        Assert.Equal("/opt/mandarin-dac-bridge", Value(install, "APP_DIR"));
        Assert.Equal("/var/lib/mandarin-dac-bridge", Value(install, "DATA_DIR"));
        Assert.Equal("mandarin-dac-bridge", Value(install, "SERVICE"));
        Assert.Equal("/etc/systemd/system/$SERVICE.service", Value(install, "UNIT"));
        Assert.Equal("mandarin-dac-bridge", Value(uninstall, "SERVICE"));
        Assert.Contains("systemctl disable --now \"$SERVICE\"", uninstall, StringComparison.Ordinal);
        Assert.Contains("rm -f \"/etc/systemd/system/$SERVICE.service\"", uninstall, StringComparison.Ordinal);
        Assert.Contains("rm -rf /opt/mandarin-dac-bridge /var/lib/mandarin-dac-bridge\n", uninstall, StringComparison.Ordinal);
    }

    // The settings hold the connections' keys and tokens: their folder is root's alone (CLAUDE.md, Secrets).
    [Fact]
    public void TheSettingsFolder_IsRootsAlone()
        => Assert.Contains("chmod 700 \"$DATA_DIR\"", Script("install.sh"), StringComparison.Ordinal);

    // The README and the site give the installer's own lines, word for word (the site's copy button copies
    // the <pre>), and no longer a Docker command.
    [Theory]
    [InlineData("install.sh")]
    [InlineData("uninstall.sh")]
    public void TheReadmeAndTheSite_GiveTheScriptsOwnLine(string script)
    {
        var line = Regex.Match(Script(script), @"^#\s+(sudo bash -c .*)$", RegexOptions.Multiline).Groups[1].Value;
        Assert.Contains($"tools/linux/{script}", line, StringComparison.Ordinal);
        var root = ComposeTests.RepoRoot();
        var readme = File.ReadAllText(Path.Combine(root, "README.md"));
        var site = File.ReadAllText(Path.Combine(root, "docs", "index.html"));
        Assert.Contains("\n" + line + "\n", readme.ReplaceLineEndings("\n"), StringComparison.Ordinal);
        Assert.Contains("<pre>" + line + "</pre>", site, StringComparison.Ordinal);
        foreach (var text in new[] { readme, site })
            Assert.DoesNotMatch(@"(?m)^\s*docker (run|build|compose up)\b", text);
    }

    // The .NET SDK stops at its first line on a machine without ICU (libicu; DietPi and other minimal
    // installs have none) unless told to run without it. The build is the same either way: the bridge
    // itself is InvariantGlobalization, so it never asks for ICU. Every call of the SDK comes after that.
    [Fact]
    public void TheBuildHere_NeedsNoIcu()
    {
        var install = Script("install.sh");
        var invariant = install.IndexOf("export DOTNET_SYSTEM_GLOBALIZATION_INVARIANT=1\n", StringComparison.Ordinal);
        Assert.True(invariant >= 0, "install.sh doesn't run the SDK without ICU");
        var first = install.IndexOf("\"$DOTNET_DIR/dotnet\"", StringComparison.Ordinal);
        Assert.True(first > invariant, "install.sh runs the SDK before telling it to run without ICU");
        var project = File.ReadAllText(Path.Combine(ComposeTests.RepoRoot(), "src", "MandarinDacBridge", "MandarinDacBridge.csproj"));
        Assert.Contains("<InvariantGlobalization>true</InvariantGlobalization>", project, StringComparison.Ordinal);
    }

    // Only UPnP is on by default: the optional connections' packages are named, never installed.
    [Fact]
    public void TheOptionalConnectionsPackages_AreNamed_NotInstalled()
    {
        var install = Script("install.sh");
        foreach (var line in install.Split('\n').Where(l => l.TrimStart().StartsWith("apt_install ", StringComparison.Ordinal)))
            Assert.DoesNotMatch(@"pulseaudio|python3|bzip2", line);
        Assert.Contains("apt install pulseaudio", install, StringComparison.Ordinal);
    }

    // On Linux the bridge is installed natively now: what it tells the owner never sends them to Docker.
    // Only a hint that shows inside a container (it says "in Docker:") may name it.
    [Fact]
    public void TheBridgesOwnMessages_DontSendTheOwnerToDocker()
    {
        var src = Path.Combine(ComposeTests.RepoRoot(), "src", "MandarinDacBridge");
        var files = Directory.EnumerateFiles(src, "*.cs", SearchOption.AllDirectories)
            .Where(f => !f.Contains($"{Path.DirectorySeparatorChar}obj{Path.DirectorySeparatorChar}", StringComparison.Ordinal)
                        && !f.Contains($"{Path.DirectorySeparatorChar}bin{Path.DirectorySeparatorChar}", StringComparison.Ordinal))
            .Append(Path.Combine(src, "Page", "index.html"));
        foreach (var file in files)
            foreach (Match m in Regex.Matches(File.ReadAllText(file), @"""[^""\n]*\bDocker\b[^""\n]*"""))
                Assert.True(m.Value.Contains("in Docker:", StringComparison.Ordinal), $"{Path.GetFileName(file)}: {m.Value}");
    }
}
