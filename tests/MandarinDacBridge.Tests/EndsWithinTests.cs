// EndsWithin: whether a task ends (finishes, fails or is cancelled) within a time, without leaving a
// timer running behind it. The tests ask "did it give up in time?", and giving up is usually an
// exception, so how the task ended doesn't matter, only that it did. It replaces
// `Task.WhenAny(t, Task.Delay(x)) == t`, whose delay kept running after t ended (CA2027).
using Xunit;

namespace MandarinDacBridge.Tests;

internal static class Ending
{
    public static async Task<bool> EndsWithin(this Task task, TimeSpan within)
    {
        try { await task.WaitAsync(within).ConfigureAwait(false); }
        catch (TimeoutException) when (!task.IsCompleted) { return false; }
        // The task itself failed or was cancelled within the time: it ended, which is all that's asked.
        // Its exception isn't the question here; a test that cares awaits the task itself.
        catch (Exception) when (task.IsCompleted) { }
        return true;
    }
}

public class EndsWithinTests
{
    private static readonly TimeSpan Short = TimeSpan.FromMilliseconds(200);

    [Fact]
    public async Task ATaskThatFinishesInTime_Ends()
        => Assert.True(await Task.Delay(10).EndsWithin(TimeSpan.FromSeconds(5)));

    [Fact]
    public async Task ATaskThatNeverEnds_DoesNot()
        => Assert.False(await new TaskCompletionSource().Task.EndsWithin(Short));

    [Fact]
    public async Task ATaskThatFailsInTime_Ends()
        => Assert.True(await Task.FromException(new IOException("gave up")).EndsWithin(Short));

    [Fact]
    public async Task ATaskThatIsCancelledInTime_Ends()
        => Assert.True(await Task.FromCanceled(new CancellationToken(true)).EndsWithin(Short));

    [Fact]
    public async Task ATaskThatFailsWithATimeoutOfItsOwn_Ends()
        => Assert.True(await Task.FromException(new TimeoutException("its own")).EndsWithin(Short));
}
