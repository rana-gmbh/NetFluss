// Copyright (C) 2026 Rana GmbH — GPLv3. See LICENSE at the repository root.

using System.Net;
using System.Net.Sockets;

namespace NetFluss.Core;

/// <summary>A directly connected subnet: its network address and prefix length.</summary>
public readonly record struct LocalSubnet
{
    private LocalSubnet(IPAddress network, int prefixLength)
    {
        Network = network;
        PrefixLength = prefixLength;
    }

    public IPAddress Network { get; }

    public int PrefixLength { get; }

    /// <summary>
    /// The subnet <paramref name="address"/> sits in, or null for a prefix that would cover
    /// too much (shorter than /8 or /16) or a single host (/32 or /128). Mirrors the Mac's
    /// <c>LocalNetworkClassifier.IPv4Subnet</c> and <c>IPv6Subnet</c>.
    /// </summary>
    public static LocalSubnet? Create(IPAddress address, int prefixLength)
    {
        if (address.IsIPv4MappedToIPv6)
        {
            address = address.MapToIPv4();
        }

        var (minimum, maximum) = address.AddressFamily == AddressFamily.InterNetwork ? (8, 31) : (16, 127);
        if (address.AddressFamily is not (AddressFamily.InterNetwork or AddressFamily.InterNetworkV6) ||
            prefixLength < minimum || prefixLength > maximum)
        {
            return null;
        }

        var bytes = address.GetAddressBytes();
        Mask(bytes, prefixLength);
        return new LocalSubnet(new IPAddress(bytes), prefixLength);
    }

    public bool Contains(IPAddress address)
    {
        if (address.AddressFamily != Network.AddressFamily)
        {
            return false;
        }

        var bytes = address.GetAddressBytes();
        Mask(bytes, PrefixLength);
        return bytes.AsSpan().SequenceEqual(Network.GetAddressBytes());
    }

    private static void Mask(byte[] bytes, int prefixLength)
    {
        for (var i = 0; i < bytes.Length; i++)
        {
            var bits = Math.Clamp(prefixLength - i * 8, 0, 8);
            bytes[i] &= (byte)(0xFF << (8 - bits));
        }
    }
}

/// <summary>One network interface as <see cref="LocalNetworkClassifier.FromInterfaces"/> needs it.</summary>
public sealed record InterfaceSubnets(
    uint IfType,
    string Description,
    bool IsUp,
    IReadOnlyList<(IPAddress Address, int PrefixLength)> Addresses);

/// <summary>
/// Whether a remote address is on the local network rather than the internet. Port of the
/// macOS <c>LocalNetworkClassifier</c>: RFC 1918, link-local, loopback, multicast and
/// broadcast for IPv4; loopback, link-local, unique-local and multicast for IPv6; an
/// IPv4-mapped IPv6 address by its IPv4 rules; and the subnets of the PC's active,
/// non-tunnel interfaces, for LANs on other ranges. 100.64.0.0/10 (CGNAT, Tailscale) counts
/// as internet, as on the Mac.
/// </summary>
public sealed class LocalNetworkClassifier
{
    private readonly LocalSubnet[] _subnets;

    public LocalNetworkClassifier(IEnumerable<LocalSubnet> subnets) => _subnets = [.. subnets.Distinct()];

    /// <summary>The fixed ranges only, without any interface subnets.</summary>
    public static LocalNetworkClassifier BuiltInOnly { get; } = new([]);

    // Static initializers run in declaration order: this one must come after BuiltInOnly.
    private static LocalNetworkClassifier s_current = BuiltInOnly;

    /// <summary>
    /// The classifier for this PC's current interfaces. The app replaces it when an
    /// address changes, so a sample never reads the interface table itself.
    /// </summary>
    public static LocalNetworkClassifier Current
    {
        get => Volatile.Read(ref s_current);
        set => Volatile.Write(ref s_current, value ?? BuiltInOnly);
    }

    public IReadOnlyList<LocalSubnet> Subnets => _subnets;

    /// <summary>
    /// The subnets of interfaces that are up, leaving out loopback and tunnels: a VPN's
    /// address pool is not the local network. IPv6 link-local is a built-in range already.
    /// </summary>
    public static LocalNetworkClassifier FromInterfaces(IEnumerable<InterfaceSubnets> interfaces)
    {
        var subnets = new List<LocalSubnet>();
        foreach (var candidate in interfaces)
        {
            if (!candidate.IsUp ||
                AdapterClassifier.IsNonInternetInterface(candidate.IfType, isFilterInterface: false) ||
                AdapterClassifier.IsTunnelInterface(candidate.IfType, tunnelType: 0, candidate.Description))
            {
                continue;
            }

            foreach (var (address, prefixLength) in candidate.Addresses)
            {
                if (address.IsIPv6LinkLocal || address.Equals(IPAddress.Any) || address.Equals(IPAddress.IPv6Any))
                {
                    continue;
                }

                if (LocalSubnet.Create(address, prefixLength) is { } subnet)
                {
                    subnets.Add(subnet);
                }
            }
        }

        return new LocalNetworkClassifier(subnets);
    }

    /// <summary>True for a numeric address on the local network; false for names and anything unparsable.</summary>
    public bool IsLocal(string? host)
    {
        if (string.IsNullOrEmpty(host))
        {
            return false;
        }

        var percent = host.IndexOf('%', StringComparison.Ordinal);
        var bare = percent >= 0 ? host[..percent] : host;
        return IPAddress.TryParse(bare, out var address) && IsLocal(address);
    }

    public bool IsLocal(IPAddress address)
    {
        if (address.IsIPv4MappedToIPv6)
        {
            address = address.MapToIPv4();
        }

        Span<byte> bytes = stackalloc byte[16];
        if (!address.TryWriteBytes(bytes, out var length))
        {
            return false;
        }

        var builtIn = length == 4 ? IsBuiltInIPv4(bytes[..4]) : length == 16 && IsBuiltInIPv6(bytes);
        if (builtIn)
        {
            return true;
        }

        foreach (var subnet in _subnets)
        {
            if (subnet.Contains(address))
            {
                return true;
            }
        }

        return false;
    }

    private static bool IsBuiltInIPv4(ReadOnlySpan<byte> b) =>
        b[0] == 10 ||                                   // 10.0.0.0/8
        (b[0] == 172 && (b[1] & 0xF0) == 16) ||         // 172.16.0.0/12
        (b[0] == 192 && b[1] == 168) ||                 // 192.168.0.0/16
        (b[0] == 169 && b[1] == 254) ||                 // 169.254.0.0/16, link-local
        b[0] == 127 ||                                  // 127.0.0.0/8, loopback
        (b[0] & 0xF0) == 224 ||                         // 224.0.0.0/4, multicast
        (b[0] == 255 && b[1] == 255 && b[2] == 255 && b[3] == 255); // limited broadcast

    private static bool IsBuiltInIPv6(ReadOnlySpan<byte> b)
    {
        // ::1, loopback
        if (b[..15].IndexOfAnyExcept((byte)0) < 0 && b[15] == 1)
        {
            return true;
        }

        return (b[0] == 0xFE && (b[1] & 0xC0) == 0x80) ||   // fe80::/10, link-local
               (b[0] & 0xFE) == 0xFC ||                     // fc00::/7, unique local
               b[0] == 0xFF;                                // ff00::/8, multicast
    }

    /// <summary>
    /// <paramref name="processes"/> with each process's bytes to local addresses taken out,
    /// using <paramref name="flows"/> to see where its bytes went. A process with no local
    /// flow is unchanged; a flow the sample did not carry (the helper sends the busiest 400)
    /// stays counted, as an unknown address does on the Mac.
    /// </summary>
    public IReadOnlyList<ProcessBytes> WithoutLocalTraffic(
        IReadOnlyList<ProcessBytes> processes,
        IEnumerable<(int ProcessId, IPAddress Remote, long Received, long Sent)> flows)
    {
        Dictionary<int, (long Received, long Sent)>? local = null;
        foreach (var flow in flows)
        {
            if (!IsLocal(flow.Remote))
            {
                continue;
            }

            local ??= [];
            local.TryGetValue(flow.ProcessId, out var sum);
            local[flow.ProcessId] = (sum.Received + flow.Received, sum.Sent + flow.Sent);
        }

        if (local is null)
        {
            return processes;
        }

        var result = new List<ProcessBytes>(processes.Count);
        foreach (var process in processes)
        {
            if (local.TryGetValue(process.ProcessId, out var excluded))
            {
                result.Add(process with
                {
                    Received = Math.Max(0, process.Received - excluded.Received),
                    Sent = Math.Max(0, process.Sent - excluded.Sent),
                });
            }
            else
            {
                result.Add(process);
            }
        }

        return result;
    }
}
