using Openfy.Core;
using Xunit;

namespace Openfy.Tests;

public sealed class ClayShadowBudgetTests
{
    [Fact]
    public void ContentFallsBackBeforeDisplacingChrome()
    {
        var budget = new ClayShadowBudget();
        for (int i = 0; i < ClayShadowBudget.Capacity - ClayShadowBudget.ChromeReserve; i++)
            Assert.NotNull(budget.TryAcquire(chrome: false));
        Assert.Null(budget.TryAcquire(chrome: false));

        for (int i = 0; i < ClayShadowBudget.ChromeReserve; i++)
            Assert.NotNull(budget.TryAcquire(chrome: true));
        Assert.Equal(ClayShadowBudget.Capacity, budget.InUse);
        Assert.Null(budget.TryAcquire(chrome: true));
    }

    [Fact]
    public void RecyclingMakesTheSlotAvailableAndReleaseIsIdempotent()
    {
        var budget = new ClayShadowBudget();
        var leases = Enumerable.Range(0, ClayShadowBudget.Capacity - ClayShadowBudget.ChromeReserve)
            .Select(_ => budget.TryAcquire(chrome: false)!).ToArray();
        Assert.Null(budget.TryAcquire(chrome: false));

        int notifications = 0;
        budget.SlotFreed += () =>
        {
            Assert.True(budget.HasRoom(chrome: false));
            notifications++;
        };
        leases[0].Dispose();
        leases[0].Dispose();
        Assert.Equal(1, notifications);
        Assert.Equal(ClayShadowBudget.Capacity - ClayShadowBudget.ChromeReserve - 1, budget.InUse);
        using var recycled = budget.TryAcquire(chrome: false);
        Assert.NotNull(recycled);
        Assert.Null(budget.TryAcquire(chrome: false));
    }
}
