namespace Openfy.Core;

// One lease covers all the layers of a realized surface.
public sealed class ClayShadowBudget
{
    public const int Capacity = 64;
    public const int ChromeReserve = 12;

    public int InUse { get; private set; }
    public event Action? SlotFreed;

    public bool HasRoom(bool chrome) => InUse < (chrome ? Capacity : Capacity - ChromeReserve);

    public IDisposable? TryAcquire(bool chrome)
    {
        if (!HasRoom(chrome)) return null;
        InUse++;
        return new Lease(this);
    }

    private sealed class Lease(ClayShadowBudget owner) : IDisposable
    {
        private ClayShadowBudget? budget = owner;

        public void Dispose()
        {
            if (budget is not { } released) return;
            budget = null;
            released.InUse--;
            released.SlotFreed?.Invoke();
        }
    }
}
