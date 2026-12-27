using System.Text.Json;
using Openfy.Core;
using Xunit;

public sealed class QueueRecoveryTests
{
    private static readonly JsonElement Fixture = JsonDocument.Parse(File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "queue-recovery-contract.json"))).RootElement;
    private static string[] Strings(JsonElement value) => value.Deserialize<string[]>()!;

    [Fact]
    public void TimingAndClassificationMatchContract()
    {
        var timing = Fixture.GetProperty("timing");
        Assert.Equal(timing.GetProperty("skipDelayMs").GetInt32(), QueueRecovery.SkipDelayMs);
        Assert.Equal(timing.GetProperty("retryDelaysMs").Deserialize<int[]>(), QueueRecovery.RetryDelaysMs);
        Assert.Equal(timing.GetProperty("confirmMs").GetInt32(), QueueRecovery.ConfirmMs);
        Assert.Equal(timing.GetProperty("maxConsecutiveRestrictions").GetInt32(), QueueRecovery.MaxRestrictions);
        foreach (var row in Fixture.GetProperty("classification").EnumerateArray())
        {
            string? Text(string name) => row.GetProperty(name).GetString();
            int? status = row.GetProperty("status") is { ValueKind: JsonValueKind.Number } value ? value.GetInt32() : null;
            Assert.Equal(Text("kind"), QueueRecovery.Classify(Text("code"), status, Text("availability"), Text("accessReason")).ToString(), ignoreCase: true);
        }
    }

    [Fact]
    public void SequencesMatchContract()
    {
        foreach (var sequence in Fixture.GetProperty("sequences").EnumerateArray())
        {
            var policy = new QueueRecovery();
            foreach (var step in sequence.GetProperty("steps").EnumerateArray())
            {
                RecoveryNotice? notice = null;
                switch (step.GetProperty("op").GetString())
                {
                    case "restricted": notice = policy.Restricted(step.GetProperty("id").GetString()!, step.GetProperty("hasNext").GetBoolean()); break;
                    case "transport": notice = policy.Transport(step.GetProperty("id").GetString()!, step.GetProperty("online").GetBoolean()); break;
                    case "changedItem": policy.ChangedItem(); break;
                    case "confirmed": policy.Confirmed(); break;
                    case "newQueue": policy.NewQueue(); break;
                    default: Assert.Fail("Unknown operation"); break;
                }
                if (step.TryGetProperty("action", out var action))
                {
                    Assert.Equal(action.GetString(), notice!.Action.ToString(), ignoreCase: true);
                    Assert.Equal(step.GetProperty("number").GetInt32(), notice.Number);
                }
                if (step.TryGetProperty("needsConfirmation", out var needs)) Assert.Equal(needs.GetBoolean(), policy.NeedsConfirmation);
            }
        }
    }

    [Fact]
    public void NextIndexMatchesContract()
    {
        foreach (var row in Fixture.GetProperty("nextIndex").EnumerateArray())
        {
            var policy = new QueueRecovery();
            foreach (string id in Strings(row.GetProperty("failed"))) policy.Restricted(id, true);
            int? expected = row.GetProperty("next") is { ValueKind: JsonValueKind.Number } next ? next.GetInt32() : null;
            Assert.Equal(expected, policy.NextIndex(row.GetProperty("index").GetInt32(), Strings(row.GetProperty("ids")), row.GetProperty("repeatOne").GetBoolean()));
        }
    }
}
