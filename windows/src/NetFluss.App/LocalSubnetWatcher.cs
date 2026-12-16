// Copyright (C) 2026 Rana GmbH — GPLv3. See LICENSE at the repository root.

using System.Net.NetworkInformation;
using NetFluss.Core;

namespace NetFluss.App;

/// <summary>
/// Keeps <see cref="LocalNetworkClassifier.Current"/> in step with the PC's interfaces:
/// read once at start and again whenever Windows reports an address change, never per
/// sample. The Mac does the same with its SCDynamicStore watcher.
/// </summary>
internal sealed class LocalSubnetWatcher : IDisposable
{
    internal LocalSubnetWatcher()
    {
        Refresh();
        NetworkChange.NetworkAddressChanged += OnAddressChanged;
    }

    public void Dispose() => NetworkChange.NetworkAddressChanged -= OnAddressChanged;

    private void OnAddressChanged(object? sender, EventArgs e) => Refresh();

    private static void Refresh()
    {
        try
        {
            LocalNetworkClassifier.Current = LocalNetworkClassifier.FromInterfaces(
                NetworkInterface.GetAllNetworkInterfaces().Select(Describe));
        }
        catch (NetworkInformationException)
        {
            // Keep the previous classifier; the built-in ranges hold either way.
        }
    }

    private static InterfaceSubnets Describe(NetworkInterface adapter)
    {
        // NetworkInterfaceType's values are the IANA ifType numbers AdapterClassifier uses.
        var addresses = adapter.OperationalStatus == OperationalStatus.Up
            ? adapter.GetIPProperties().UnicastAddresses.Select(a => (a.Address, a.PrefixLength)).ToList()
            : [];
        return new InterfaceSubnets(
            (uint)adapter.NetworkInterfaceType,
            adapter.Description,
            adapter.OperationalStatus == OperationalStatus.Up,
            addresses);
    }
}
