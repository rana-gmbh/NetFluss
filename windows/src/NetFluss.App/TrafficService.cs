// Copyright (C) 2026 Rana GmbH — GPLv3. See LICENSE at the repository root.

using System.Windows.Threading;
using NetFluss.Core;
using NetFluss.Native;

namespace NetFluss.App;

/// <summary>Whether per-app traffic can be shown, and if not, why not.</summary>
internal enum TrafficAvailability
{
    /// <summary>Nothing has asked for it yet.</summary>
    Idle,

    /// <summary>Sampling, from the helper or an in-process trace.</summary>
    Running,

    /// <summary>
    /// The helper service is not installed and this process cannot trace on its own. Shown
    /// as an offer to install it, the way macOS offers its privileged helper.
    /// </summary>
    NeedsHelper,

    /// <summary>The helper is installed but older than this app; it needs reinstalling.</summary>
    HelperOutdated,

    /// <summary>The helper is there but Windows refused it the trace — reported, not hidden.</summary>
    HelperFailed,
}

/// <summary>One sampling interval of per-process traffic, names resolved.</summary>
internal sealed record TrafficSample(
    TimeSpan Elapsed,
    IReadOnlyList<ProcessBytes> Processes,
    IReadOnlyDictionary<FlowKey, (long Received, long Sent)> Flows,
    IReadOnlyDictionary<int, string> ProcessNames);

/// <summary>
/// Per-process traffic for Top Apps, the Network Slice and app statistics.
///
/// <para><b>Demand-driven.</b> Each consumer takes a token while it is on screen (or, for
/// statistics, while collection is switched on) and disposes it when it is not. The trace
/// runs only while at least one token is held: the Kernel-Network provider reports every
/// send and receive, and paying for that while the popover is closed would repeat the
/// energy mistake the Mac app spent a release fixing.</para>
///
/// <para><b>Sources.</b> The helper service when it is installed — it runs the trace as
/// LocalSystem, which is the only identity Windows lets enable this provider by default.
/// Failing that, an in-process trace, which works when NetFluss itself was started as
/// administrator. Failing both, <see cref="TrafficAvailability.NeedsHelper"/>.</para>
/// </summary>
internal sealed class TrafficService : IDisposable
{
    private static readonly TimeSpan SampleInterval = TimeSpan.FromSeconds(1);

    private readonly DispatcherTimer _timer;
    private readonly ProcessNames _names = new();
    private readonly HelperClient _helper;

    /// <summary>With <see cref="TrafficAvailability.HelperOutdated"/>: the mismatch is the app's, not the helper's.</summary>
    internal bool HelperIsNewer => _helper.IsNewerThanApp;
    private KernelNetworkTrace? _local;
    private int _demand;
    private int _flowDemand;
    private bool _helperStreaming;
    private bool _localUnavailable;
    private bool _excludeLocalNetwork;

    internal TrafficService(HelperClient helper)
    {
        _helper = helper;
        _helper.TrafficReceived += OnHelperTraffic;
        _helper.ConnectionChanged += (_, _) => Reevaluate();

        _timer = new DispatcherTimer(DispatcherPriority.Background) { Interval = SampleInterval };
        _timer.Tick += (_, _) => SampleLocal();
    }

    /// <summary>Raised on the UI thread once per interval while running.</summary>
    internal event EventHandler<TrafficSample>? Sampled;

    internal event EventHandler? AvailabilityChanged;

    internal TrafficAvailability Availability { get; private set; } = TrafficAvailability.Idle;

    /// <summary>
    /// Takes bytes to local addresses out of each process before <see cref="Sampled"/>,
    /// so Top Apps shows internet traffic only. Flows stay complete for the Network Slice.
    /// Seeing where bytes went needs per-flow detail, so while this is on every share asks
    /// the helper for it, not only the Network Slice's.
    /// </summary>
    internal bool ExcludeLocalNetwork
    {
        get => _excludeLocalNetwork;
        set
        {
            if (_excludeLocalNetwork == value)
            {
                return;
            }

            _excludeLocalNetwork = value;
            UpdateFlowWish();
        }
    }

    private readonly Dictionary<string, DateTime> _recentNames = new(StringComparer.OrdinalIgnoreCase);

    /// <summary>
    /// Apps that moved data in the last minute, for the "hide an app" picker — the Mac's
    /// "Apps that used bandwidth in the last 60 seconds".
    /// </summary>
    internal IReadOnlyList<string> RecentAppNames()
    {
        var cutoff = DateTime.UtcNow.AddSeconds(-60);
        return [.. _recentNames.Where(p => p.Value >= cutoff).Select(p => p.Key).Order(StringComparer.CurrentCultureIgnoreCase)];
    }

    private void Remember(TrafficSample sample)
    {
        var now = DateTime.UtcNow;
        foreach (var process in sample.Processes)
        {
            if (process.Received + process.Sent > 0)
            {
                _recentNames[process.Name] = now;
            }
        }

        if (_recentNames.Count > 512)
        {
            foreach (var stale in _recentNames.Where(p => p.Value < now.AddMinutes(-10)).Select(p => p.Key).ToList())
            {
                _recentNames.Remove(stale);
            }
        }
    }

    /// <summary>
    /// Takes a share of the demand; sampling runs while any share is held. A share with
    /// <paramref name="flows"/> also asks for per-flow detail, which only the Network Slice
    /// needs and which costs the helper a larger message every second.
    /// </summary>
    internal IDisposable Acquire(bool flows = false)
    {
        _demand++;
        if (flows)
        {
            _flowDemand++;
        }

        UpdateFlowWish();
        Reevaluate();
        return new Lease(this, flows);
    }

    private void Release(bool flows)
    {
        _demand = Math.Max(0, _demand - 1);
        if (flows)
        {
            _flowDemand = Math.Max(0, _flowDemand - 1);
        }

        UpdateFlowWish();
        Reevaluate();
    }

    private void UpdateFlowWish() => _helper.SetWantsFlows(_flowDemand > 0 || (_excludeLocalNetwork && _demand > 0));

    private void Reevaluate()
    {
        if (_demand == 0)
        {
            StopAll();
            SetAvailability(TrafficAvailability.Idle);
            return;
        }

        // The helper wins whenever it is reachable: it can see every process, including
        // elevated ones an in-process trace in an unelevated session could not name.
        if (_helper.IsConnected)
        {
            StopLocal();
            if (!_helper.IsCurrentVersion)
            {
                SetAvailability(TrafficAvailability.HelperOutdated);
                return;
            }

            if (!_helperStreaming)
            {
                _helperStreaming = true;
                _helper.Subscribe();
            }

            SetAvailability(_helper.HelperTraceStatus is "AccessDenied" or "Failed"
                ? TrafficAvailability.HelperFailed
                : TrafficAvailability.Running);
            return;
        }

        _helperStreaming = false;

        if (_local is null && !_localUnavailable)
        {
            var trace = new KernelNetworkTrace(KernelNetworkTrace.AppSessionName);
            if (trace.Start() == TraceStatus.Running)
            {
                _local = trace;
                _timer.Start();
            }
            else
            {
                // A process's elevation cannot change while it runs, so a refusal now is a
                // refusal for good. Retrying on every popover open would only churn ETW
                // sessions.
                _localUnavailable = true;
                trace.Dispose();
            }
        }

        SetAvailability(_local is not null ? TrafficAvailability.Running : TrafficAvailability.NeedsHelper);

        // Keep trying the helper in the background: the user may be installing it right now
        // from the very button the NeedsHelper state shows.
        _helper.EnsureConnecting();
    }

    private void StopAll()
    {
        StopLocal();
        if (_helperStreaming)
        {
            _helperStreaming = false;
            _helper.Unsubscribe();
        }
    }

    private void StopLocal()
    {
        _timer.Stop();
        _local?.Dispose();
        _local = null;
    }

    private void SampleLocal()
    {
        if (_local is null)
        {
            return;
        }

        var snapshot = _local.TakeSnapshot();
        var processes = snapshot.ByProcess
            .Select(p => new ProcessBytes(p.Key, _names.Resolve(p.Key), p.Value.Received, p.Value.Sent))
            .ToList();

        var names = processes.ToDictionary(p => p.ProcessId, p => p.Name);
        foreach (var flow in snapshot.ByFlow.Keys)
        {
            names.TryAdd(flow.ProcessId, _names.Resolve(flow.ProcessId));
        }

        var sample = new TrafficSample(snapshot.Elapsed, processes, snapshot.ByFlow, names);
        Remember(sample);
        Sampled?.Invoke(this, WithoutLocalTraffic(sample));
    }

    private void OnHelperTraffic(object? sender, TrafficSample sample)
    {
        if (_helperStreaming)
        {
            Remember(sample);
            Sampled?.Invoke(this, WithoutLocalTraffic(sample));
        }
    }

    /// <summary>
    /// The sample with local traffic taken out of its processes while the setting is on.
    /// A helper sample from before it started sending flows has none to go by and passes
    /// through unchanged, for that one second.
    /// </summary>
    private TrafficSample WithoutLocalTraffic(TrafficSample sample)
    {
        if (!_excludeLocalNetwork || sample.Flows.Count == 0)
        {
            return sample;
        }

        var flows = sample.Flows.Select(f => (f.Key.ProcessId, f.Key.RemoteAddress, f.Value.Received, f.Value.Sent));
        return sample with { Processes = LocalNetworkClassifier.Current.WithoutLocalTraffic(sample.Processes, flows) };
    }

    private void SetAvailability(TrafficAvailability value)
    {
        if (Availability == value)
        {
            return;
        }

        Availability = value;
        AvailabilityChanged?.Invoke(this, EventArgs.Empty);
    }

    public void Dispose()
    {
        StopAll();
        _helper.TrafficReceived -= OnHelperTraffic;
    }

    private sealed class Lease(TrafficService owner, bool flows) : IDisposable
    {
        private bool _released;

        public void Dispose()
        {
            if (_released)
            {
                return;
            }

            _released = true;
            owner.Release(flows);
        }
    }
}
