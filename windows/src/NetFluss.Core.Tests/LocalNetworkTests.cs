// Copyright (C) 2026 Rana GmbH — GPLv3. See LICENSE at the repository root.

using System.Net;
using NetFluss.Core;
using Xunit;

namespace NetFluss.Core.Tests;

/// <summary>The local-network classifier and the Top Apps filter, against the Mac's cases.</summary>
public sealed class LocalNetworkTests
{
    private const uint Ethernet = 6;
    private const uint Wifi = 71;
    private const uint Loopback = 24;
    private const uint Tunnel = 131;

    private static readonly LocalNetworkClassifier BuiltIn = LocalNetworkClassifier.BuiltInOnly;

    [Theory]
    [InlineData("10.0.0.1", true)]
    [InlineData("10.255.255.255", true)]
    [InlineData("9.255.255.255", false)]
    [InlineData("11.0.0.0", false)]
    [InlineData("172.16.0.1", true)]
    [InlineData("172.31.255.255", true)]
    [InlineData("172.15.255.255", false)]
    [InlineData("172.32.0.0", false)]
    [InlineData("192.168.1.10", true)]
    [InlineData("192.169.0.1", false)]
    [InlineData("169.254.1.1", true)]
    [InlineData("127.0.0.1", true)]
    [InlineData("224.0.0.251", true)]
    [InlineData("239.255.255.250", true)]
    [InlineData("240.0.0.1", false)]
    [InlineData("255.255.255.255", true)]
    [InlineData("100.64.0.1", false)]
    [InlineData("8.8.8.8", false)]
    [InlineData("0.0.0.0", false)]
    public void IPv4BuiltInRanges(string host, bool expected) => Assert.Equal(expected, BuiltIn.IsLocal(host));

    [Theory]
    [InlineData("::1", true)]
    [InlineData("::2", false)]
    [InlineData("::", false)]
    [InlineData("fe80::1", true)]
    [InlineData("fe80::1%12", true)]
    [InlineData("febf::1", true)]
    [InlineData("fec0::1", false)]
    [InlineData("fc00::1", true)]
    [InlineData("fd12:3456::1", true)]
    [InlineData("fe00::1", false)]
    [InlineData("ff02::fb", true)]
    [InlineData("2001:4860:4860::8888", false)]
    public void IPv6BuiltInRanges(string host, bool expected) => Assert.Equal(expected, BuiltIn.IsLocal(host));

    [Theory]
    [InlineData("::ffff:192.168.1.1", true)]
    [InlineData("::ffff:8.8.8.8", false)]
    [InlineData("example.com", false)]
    [InlineData("", false)]
    [InlineData(null, false)]
    public void MappedAddressesAndNames(string? host, bool expected) => Assert.Equal(expected, BuiltIn.IsLocal(host));

    [Fact]
    public void InterfaceSubnetsCoverLansOnOtherRanges()
    {
        var classifier = LocalNetworkClassifier.FromInterfaces(
        [
            Adapter(Ethernet, "Intel Ethernet", up: true, ("100.70.5.20", 24), ("2001:db8:1:2::20", 64), ("fe80::1234", 64)),
        ]);

        Assert.True(classifier.IsLocal("100.70.5.1"));
        Assert.True(classifier.IsLocal("100.70.5.254"));
        Assert.False(classifier.IsLocal("100.70.6.1"));
        Assert.True(classifier.IsLocal("2001:db8:1:2::99"));
        Assert.False(classifier.IsLocal("2001:db8:1:3::99"));
        Assert.Equal(2, classifier.Subnets.Count);
    }

    [Fact]
    public void TunnelsLoopbackAndDownAdaptersAddNoSubnets()
    {
        var classifier = LocalNetworkClassifier.FromInterfaces(
        [
            Adapter(Tunnel, "Teredo Tunneling Pseudo-Interface", up: true, ("100.80.0.2", 16)),
            Adapter(Ethernet, "WireGuard Tunnel", up: true, ("100.81.0.2", 16)),
            Adapter(Loopback, "Software Loopback Interface 1", up: true, ("100.82.0.2", 16)),
            Adapter(Wifi, "Intel Wi-Fi", up: false, ("100.83.0.2", 16)),
        ]);

        Assert.Empty(classifier.Subnets);
        Assert.False(classifier.IsLocal("100.80.0.9"));
        Assert.False(classifier.IsLocal("100.81.0.9"));
        Assert.False(classifier.IsLocal("100.83.0.9"));
    }

    [Theory]
    [InlineData("100.70.5.20", 7)]
    [InlineData("100.70.5.20", 32)]
    [InlineData("2001:db8::1", 15)]
    [InlineData("2001:db8::1", 128)]
    public void PrefixesTooWideOrSingleHostsAreIgnored(string address, int prefixLength)
        => Assert.Null(LocalSubnet.Create(IPAddress.Parse(address), prefixLength));

    [Fact]
    public void DuplicateSubnetsAreKeptOnce()
    {
        var classifier = LocalNetworkClassifier.FromInterfaces(
        [
            Adapter(Ethernet, "Ethernet", up: true, ("100.70.5.20", 24)),
            Adapter(Wifi, "Wi-Fi", up: true, ("100.70.5.21", 24)),
        ]);

        Assert.Single(classifier.Subnets);
    }

    [Fact]
    public void LocalFlowBytesAreTakenOutOfTheirProcess()
    {
        var processes = new List<ProcessBytes>
        {
            new(10, "chrome", 5_000, 1_000),
            new(20, "nas-sync", 9_000, 9_000),
            new(30, "spotify", 700, 70),
        };
        var flows = new List<(int, IPAddress, long, long)>
        {
            (10, IPAddress.Parse("142.250.1.1"), 4_000, 600),
            (10, IPAddress.Parse("192.168.1.50"), 1_000, 400),
            (20, IPAddress.Parse("192.168.1.20"), 9_000, 9_000),
            (30, IPAddress.Parse("35.186.224.1"), 700, 70),
        };

        var result = BuiltIn.WithoutLocalTraffic(processes, flows);

        Assert.Equal(new ProcessBytes(10, "chrome", 4_000, 600), result[0]);
        Assert.Equal(new ProcessBytes(20, "nas-sync", 0, 0), result[1]);
        Assert.Equal(new ProcessBytes(30, "spotify", 700, 70), result[2]);
    }

    [Fact]
    public void FilteringNeverGoesBelowZero()
    {
        // The helper's process totals and its flows are separate numbers; never let a
        // larger flow sum make a process negative.
        var result = BuiltIn.WithoutLocalTraffic(
            [new ProcessBytes(10, "app", 100, 50)],
            [(10, IPAddress.Parse("10.0.0.2"), 400, 80)]);

        Assert.Equal(new ProcessBytes(10, "app", 0, 0), result[0]);
    }

    [Fact]
    public void WithoutLocalFlowsTheProcessesAreReturnedAsTheyAre()
    {
        IReadOnlyList<ProcessBytes> processes = [new ProcessBytes(10, "app", 100, 50)];

        var result = BuiltIn.WithoutLocalTraffic(processes, [(10, IPAddress.Parse("1.1.1.1"), 100, 50)]);

        Assert.Same(processes, result);
    }

    [Fact]
    public void FlowsWithoutAProcessEntryChangeNothing()
    {
        var result = BuiltIn.WithoutLocalTraffic(
            [new ProcessBytes(10, "app", 100, 50)],
            [(99, IPAddress.Parse("192.168.0.9"), 400, 80)]);

        Assert.Equal(new ProcessBytes(10, "app", 100, 50), result[0]);
    }

    private static InterfaceSubnets Adapter(uint ifType, string description, bool up, params (string Address, int Prefix)[] addresses)
        => new(ifType, description, up, [.. addresses.Select(a => (IPAddress.Parse(a.Address), a.Prefix))]);
}
