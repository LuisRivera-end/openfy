using System.Buffers.Binary;
using System.Net;
using System.Net.Http.Headers;
using Openfy.Core;
using Xunit;

namespace Openfy.Tests;

public sealed class VideoStartupTests
{
    [Fact]
    public void OnlyTheSelectedDeckWaitsAndOnlyAfterItHasEnoughAudio()
    {
        var gate = new VideoStartGate(8, "abcdefghijk", 35.5);
        Assert.True(gate.CanStart(7, 0));
        Assert.True(gate.Waiting);
        Assert.False(gate.CanStart(8, 9000));
        Assert.False(gate.CanStart(8, 9799));
        Assert.True(gate.CanStart(8, 9800));
        Assert.False(gate.Waiting);
        Assert.True(gate.CanStart(8, 9900));
    }

    [Theory]
    [InlineData(true)]
    [InlineData(false)]
    public void FrameAndAudioCanArriveInEitherOrder(bool videoFirst)
    {
        var gate = new VideoStartGate(3, "abcdefghijk", 0);
        if (!videoFirst) Assert.False(gate.CanStart(3, 100));
        gate.FrameReady();
        Assert.True(gate.Waiting);
        Assert.True(gate.CanStart(3, 120));
        Assert.False(gate.Waiting);
    }

    [Fact]
    public void ReopeningNeedsAFreshFrameAndNeverExtendsTheAudioDeadline()
    {
        var gate = new VideoStartGate(3, "abcdefghijk", 0);
        Assert.False(gate.CanStart(3, 2000));
        gate.FrameReady();
        Assert.True(gate.RetryOpening());
        Assert.False(gate.CanStart(3, 2799));
        Assert.True(gate.CanStart(3, 2800));
        Assert.False(gate.RetryOpening());
        var recovered = new VideoStartGate(4, "abcdefghijk", 0);
        Assert.True(recovered.RetryOpening());
        Assert.False(recovered.CanStart(4, 10));
        recovered.FrameReady();
        Assert.True(recovered.CanStart(4, 50));
    }

    [Fact]
    public void DismissalOrFailureFreesAudioAndLateFramesCannotStartAnotherDeck()
    {
        var old = new VideoStartGate(1, "abcdefghijk", 0);
        Assert.False(old.CanStart(1, 100));
        old.Release();
        var next = new VideoStartGate(2, "abcdefghijk", 0);
        old.FrameReady();
        Assert.True(old.CanStart(1, 101));
        Assert.False(next.CanStart(2, 102));
    }

    [Theory]
    [InlineData(0)]
    [InlineData(1)]
    public void FlatSegmentHintsUseTheEndOfTheIndexAndRejectInvalidOffsets(int version)
    {
        int header = version == 0 ? 24 : 32;
        byte[] data = new byte[header + 24];
        data[0] = (byte)version;
        data[header - 5] = 40;
        data[header - 1] = 2;
        BinaryPrimitives.WriteInt32BigEndian(data.AsSpan(header), 8192);
        BinaryPrimitives.WriteInt32BigEndian(data.AsSpan(header + 12), 4096);
        Assert.Equal(new long[] { 1040, 9232 }, FragmentedMp4Stream.SegmentOffsets(data, 1000, 13328));
        Assert.Empty(FragmentedMp4Stream.SegmentOffsets(data, 1000, 13327));
        Assert.Empty(FragmentedMp4Stream.SegmentOffsets(data.AsSpan(0, data.Length - 1), 1000, 13328));
        data[header] = 128; // A nested index must not be treated as a media range.
        Assert.Empty(FragmentedMp4Stream.SegmentOffsets(data, 1000, 13328));
        Assert.Empty(FragmentedMp4Stream.SegmentOffsets([], 0, 0));
    }

    [Fact]
    public void MetadataReadsOverlapWithinABoundedWindowAndStaySeparateFromTheAudioCache()
    {
        var handler = new Pages();
        using var client = new HttpClient(handler);
        using var source = new HttpRangeStream(client, "https://example.test/audio");
        using var meta = source.CreateMetadataView();
        Assert.Equal(0, meta.ReadByte());
        meta.Prefetch([0, 16384, 16385, 32768, 49152, 65536, 81920]);
        Assert.Equal(5, handler.Reads.Count);
        handler.Release.SetResult();
        for (int i = 1; i <= 5; i++)
        {
            meta.Position = i * 16384 + 10;
            Assert.Equal(i, meta.ReadByte());
        }
        Assert.Equal(6, handler.Reads.Count);
        Assert.Equal(0, source.Position);
        Assert.Equal(0, source.ReadByte());
        Assert.Equal(7, handler.Reads.Count);
    }

    private sealed class Pages : HttpMessageHandler
    {
        public List<long> Reads { get; } = [];
        public TaskCompletionSource Release { get; } = new(TaskCreationOptions.RunContinuationsAsynchronously);
        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            const int size = 6 * 16384;
            if (request.Method == HttpMethod.Head)
            {
                var response = new HttpResponseMessage(HttpStatusCode.OK) { Content = new ByteArrayContent([]) };
                response.Content.Headers.ContentLength = size;
                return response;
            }
            var range = request.Headers.Range!.Ranges.Single();
            long from = range.From!.Value, to = range.To!.Value;
            Reads.Add(from);
            if (from > 0) await Release.Task.WaitAsync(token);
            var body = new ByteArrayContent(Enumerable.Repeat((byte)(from / 16384), (int)(to - from + 1)).ToArray());
            body.Headers.ContentRange = new ContentRangeHeaderValue(from, to, size);
            return new HttpResponseMessage(HttpStatusCode.PartialContent) { Content = body };
        }
    }
}
