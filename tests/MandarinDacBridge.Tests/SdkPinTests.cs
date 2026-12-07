// The .NET SDK that builds the bridge is pinned (global.json) to the major version the bridge targets.
// Unpinned, `dotnet` takes the newest SDK on the machine: when GitHub's runners gained the .NET 11 SDK
// (2026-12), its new analyzer rules (CA2026, CA2027) became errors on code nobody had touched, and
// every check failed on all three systems. A new SDK's rules arrive by moving this pin, on purpose.
using System.Text.Json;
using System.Text.RegularExpressions;
using Xunit;

namespace MandarinDacBridge.Tests;

public class SdkPinTests
{
    // The problem with global.json's pin, or null when it holds: same major as the target framework,
    // and a roll-forward that stays within that major.
    internal static string? PinProblem(string globalJson, string csproj)
    {
        var target = Regex.Match(csproj, @"<TargetFramework>net(\d+)\.\d+</TargetFramework>");
        if (!target.Success) return "the project's TargetFramework wasn't found";
        var sdk = JsonElement.Parse(globalJson).TryGetProperty("sdk", out var s) ? s : default;
        if (sdk.ValueKind != JsonValueKind.Object || !sdk.TryGetProperty("version", out var v)) return "global.json pins no SDK version";
        var major = v.GetString()?.Split('.')[0];
        if (major != target.Groups[1].Value) return $"global.json pins SDK {v.GetString()}, but the bridge targets net{target.Groups[1].Value}";
        var roll = sdk.TryGetProperty("rollForward", out var r) ? r.GetString() : "latestPatch";
        if (roll is "major" or "latestMajor" or "disable" or null) return $"rollForward {roll ?? "(none)"} doesn't stay within .NET {major}";
        return null;
    }

    [Fact]
    public void TheSdk_IsPinnedToTheMajorVersionTheBridgeTargets()
    {
        var root = ComposeTests.RepoRoot();
        var globalJson = Path.Combine(root, "global.json");
        Assert.True(File.Exists(globalJson), "global.json is missing: the newest SDK on the machine would build the bridge");
        Assert.Null(PinProblem(File.ReadAllText(globalJson),
            File.ReadAllText(Path.Combine(root, "src", "MandarinDacBridge", "MandarinDacBridge.csproj"))));
    }

    [Fact]
    public void TheCheck_RefusesAPinThatLetsAnotherMajorIn()
    {
        const string Proj = "<Project><PropertyGroup><TargetFramework>net10.0</TargetFramework></PropertyGroup></Project>";
        Assert.Null(PinProblem("""{"sdk":{"version":"10.0.100","rollForward":"latestFeature"}}""", Proj));
        Assert.Null(PinProblem("""{"sdk":{"version":"10.0.404"}}""", Proj));
        Assert.NotNull(PinProblem("""{"sdk":{"version":"10.0.100","rollForward":"latestMajor"}}""", Proj));
        Assert.NotNull(PinProblem("""{"sdk":{"version":"11.0.100"}}""", Proj));
        Assert.NotNull(PinProblem("""{"msbuild-sdks":{}}""", Proj));
        Assert.NotNull(PinProblem("""{"sdk":{"version":"10.0.100"}}""", "<Project/>"));
    }
}
