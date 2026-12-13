// Copyright (C) 2026 Rana GmbH — GPLv3. See LICENSE at the repository root.

using System.IO;
using System.Windows;
using System.Windows.Controls;
using Microsoft.Win32;
using NetFluss.Core;
using NetFluss.Core.SettingsProfile;
using NetFluss.Native;

namespace NetFluss.App.Settings;

/// <summary>
/// General › Transfer Settings: export the setup to a <c>.netfluss</c> file and import one
/// written on another PC or a Mac (docs/SETTINGS-PROFILE.md). The choices open inline under
/// the card, like the VPN page's IKEv2 form; all the logic is in NetFluss.Core.SettingsProfile.
/// </summary>
internal static class TransferSettingsCard
{
    private const int MinimumPasswordLength = 8;

    internal static FrameworkElement Build(PreferencesContext context, Window owner)
    {
        var panel = new StackPanel { Visibility = Visibility.Collapsed };
        var status = Kit.Caption(string.Empty);
        status.Visibility = Visibility.Collapsed;

        var export = Kit.Button(Kit.L("Export Settings…"), () => ShowExport(context, owner, panel, status));
        var import = Kit.Button(Kit.L("Import Settings…"), () => ShowImport(context, owner, panel, status));
        import.Margin = new Thickness(8, 0, 0, 0);

        var left = new StackPanel();
        left.Children.Add(Kit.Text(Kit.L("Export your settings to a file and import them on another computer, Mac or Windows.")));
        left.Children.Add(status);

        // Collapsed, the panel takes no room, margin included.
        return Kit.Card(left, Kit.Row(export, import), panel);
    }

    // ===================================== Export =====================================

    private static void ShowExport(PreferencesContext context, Window owner, StackPanel panel, TextBlock status)
    {
        SetStatus(status, null, warning: false);
        panel.Children.Clear();
        panel.Children.Add(Kit.Text(Kit.L("Export Settings"), 14, "TextBrush", FontWeights.SemiBold));

        var boxes = new List<(string Section, CheckBox Box)>();
        foreach (var section in ProfileSections.All)
        {
            var box = SectionBox(section, isChecked: section != ProfileSections.Vpn);
            boxes.Add((section, box));
            panel.Children.Add(box);
        }

        var vpnBox = boxes.First(b => b.Section == ProfileSections.Vpn).Box;
        panel.Children.Add(Kit.Caption(Kit.L("VPN profiles and passwords are only exported in a password-protected file.")));

        var password = new PasswordBox { Width = 240 };
        var confirm = new PasswordBox { Width = 240 };
        var passwords = PasswordGrid(("Password", password), ("Confirm Password", confirm));
        passwords.Visibility = Visibility.Collapsed;
        panel.Children.Add(passwords);

        void SyncPasswords() => passwords.Visibility = vpnBox.IsChecked == true ? Visibility.Visible : Visibility.Collapsed;
        vpnBox.Checked += (_, _) => SyncPasswords();
        vpnBox.Unchecked += (_, _) => SyncPasswords();

        var error = Warning();
        panel.Children.Add(error);

        Button? run = null;
        run = Kit.Button(Kit.L("Export"), async () =>
        {
            var sections = boxes.Where(b => b.Box.IsChecked == true).Select(b => b.Section).ToList();
            if (sections.Count == 0)
            {
                return;
            }

            string? secret = null;
            if (sections.Contains(ProfileSections.Vpn))
            {
                if (password.Password.Length < MinimumPasswordLength)
                {
                    Show(error, Kit.L("Use at least 8 characters."));
                    return;
                }

                if (password.Password != confirm.Password)
                {
                    Show(error, Kit.L("The passwords don't match."));
                    return;
                }

                secret = password.Password;
            }

            Show(error, null);
            var dialog = new SaveFileDialog
            {
                Filter = FileFilter(),
                FileName = $"NetFluss {DateTime.Now:yyyy-MM-dd}",
                DefaultExt = ".netfluss",
                AddExtension = true,
                OverwritePrompt = true,
            };
            if (dialog.ShowDialog(owner) != true)
            {
                return;
            }

            run!.IsEnabled = false;
            try
            {
                var report = new ProfileReport();
                var content = ProfileExporter.Build(MakeEnvironment(context), sections, encrypted: secret is not null, report);
                var appVersion = HelperClient.AppVersion;
                var json = await Task.Run(() => ProfileFile.Write(content, secret, DateTimeOffset.UtcNow, appVersion));
                var path = dialog.FileName;
                var temporary = path + ".tmp";
                await File.WriteAllTextAsync(temporary, json);
                File.Move(temporary, path, overwrite: true);

                password.Clear();
                confirm.Clear();
                panel.Visibility = Visibility.Collapsed;
                SetStatus(status, WithSkipped(Kit.L("Settings exported."), report), warning: report.Skipped.Count > 0);
            }
            catch (Exception e)
            {
                // The edge of an async void handler: anything unexpected is reported, not thrown.
                CrashLog.Write("settings export", e);
                Show(error, Kit.L("The settings could not be exported: {0}", e.Message));
            }
            finally
            {
                run!.IsEnabled = true;
            }
        }, accent: true);

        panel.Children.Add(Buttons(panel, run));
        panel.Visibility = Visibility.Visible;
    }

    // ===================================== Import =====================================

    private static void ShowImport(PreferencesContext context, Window owner, StackPanel panel, TextBlock status)
    {
        SetStatus(status, null, warning: false);
        var dialog = new OpenFileDialog { Filter = FileFilter(), CheckFileExists = true };
        if (dialog.ShowDialog(owner) != true)
        {
            return;
        }

        ProfileHeader header;
        try
        {
            header = ProfileFile.ReadHeader(File.ReadAllText(dialog.FileName));
        }
        catch (ProfileException e)
        {
            panel.Visibility = Visibility.Collapsed;
            SetStatus(status, e.Describe(), warning: true);
            return;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
            panel.Visibility = Visibility.Collapsed;
            SetStatus(status, Kit.L("The settings could not be imported: {0}", e.Message), warning: true);
            return;
        }

        panel.Children.Clear();
        panel.Children.Add(Kit.Text(Kit.L("Import Settings"), 14, "TextBrush", FontWeights.SemiBold));

        var platform = header.Platform switch
        {
            ProfileFile.MacPlatform => "macOS",
            ProfileFile.WindowsPlatform => "Windows",
            _ => header.Platform,
        };
        var date = header.CreatedAt?.ToLocalTime().ToString("g", Localization.Culture) ?? "–";
        panel.Children.Add(Kit.Caption(Kit.L("Exported from {0} on {1}.", platform, date)));

        var boxes = header.Sections.Select(section => (Section: section, Box: SectionBox(section, isChecked: true))).ToList();
        foreach (var (_, box) in boxes)
        {
            panel.Children.Add(box);
        }

        var password = new PasswordBox { Width = 240 };
        if (header.IsEncrypted)
        {
            var prompt = Kit.Caption(Kit.L("Enter the password for this file."));
            prompt.Margin = new Thickness(0, 10, 0, 0);
            panel.Children.Add(prompt);
            panel.Children.Add(PasswordGrid(("Password", password)));
        }

        var note = Kit.Caption(Kit.L("Checked sections replace the current ones. VPN profiles and DNS presets are added; nothing is deleted."));
        note.Margin = new Thickness(0, 10, 0, 0);
        panel.Children.Add(note);

        var error = Warning();
        panel.Children.Add(error);

        Button? run = null;
        run = Kit.Button(Kit.L("Import"), async () =>
        {
            var sections = boxes.Where(b => b.Box.IsChecked == true).Select(b => b.Section).ToList();
            if (sections.Count == 0)
            {
                return;
            }

            run!.IsEnabled = false;
            try
            {
                var secret = header.IsEncrypted ? password.Password : null;
                ProfileContent content;
                try
                {
                    content = await Task.Run(() => ProfileFile.Open(header, secret));
                }
                catch (ProfileException e)
                {
                    Show(error, e.Describe());
                    return;
                }

                // On the UI thread: the settings it changes are bound to what is on screen.
                var report = await ProfileImporter.ApplyAsync(content, sections, MakeEnvironment(context));
                password.Clear();
                panel.Visibility = Visibility.Collapsed;

                // A message box rather than the caption: a new language rebuilds this page.
                System.Windows.MessageBox.Show(
                    owner,
                    WithSkipped(Kit.L("Settings imported."), report),
                    "NetFluss",
                    MessageBoxButton.OK,
                    report.Skipped.Count > 0 ? MessageBoxImage.Warning : MessageBoxImage.Information);
            }
            catch (Exception e)
            {
                CrashLog.Write("settings import", e);
                Show(error, Kit.L("The settings could not be imported: {0}", e.Message));
            }
            finally
            {
                run!.IsEnabled = true;
            }
        }, accent: true);

        panel.Children.Add(Buttons(panel, run));
        panel.Visibility = Visibility.Visible;
    }

    // ===================================== Pieces =====================================

    /// <summary>The app's services, as the profile code sees them.</summary>
    private static ProfileEnvironment MakeEnvironment(PreferencesContext context) => new()
    {
        Settings = context.Settings,
        EditSettings = context.Store.Batch,
        Adapters = [.. context.Monitor.AllAdapters.Select(a => new ProfileAdapterInfo(a.Id, a.DisplayName))],
        Credentials = new CredentialVault(),
        RouterAccount = kind => RouterService.Account(context.Routers.Host(kind)),
        Vpn = context.Vpn,
        History = new StoreHistoryHost(context.Statistics.Store, context.SpeedTests()),
    };

    private static string FileFilter() => $"{Kit.L("NetFluss settings")} (*.netfluss)|*.netfluss";

    private static string WithSkipped(string headline, ProfileReport report)
        => report.Skipped.Count == 0
            ? headline
            : headline + "\n\n" + Kit.L("Some items were skipped:") + "\n" + string.Join("\n", report.Skipped.Select(s => "• " + s));

    private static CheckBox SectionBox(string section, bool isChecked)
    {
        var box = new CheckBox
        {
            Content = Kit.Text(Kit.L(ProfileSections.TitleKey(section)), 13),
            IsChecked = isChecked,
            Margin = new Thickness(0, 8, 0, 0),
            VerticalContentAlignment = VerticalAlignment.Center,
        };
        return box;
    }

    private static Grid PasswordGrid(params (string Label, PasswordBox Box)[] rows)
    {
        var grid = new Grid { Margin = new Thickness(0, 6, 0, 0), HorizontalAlignment = HorizontalAlignment.Left };
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(160) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        for (var i = 0; i < rows.Length; i++)
        {
            grid.RowDefinitions.Add(new RowDefinition());
            var label = Kit.Text(Kit.L(rows[i].Label), 13);
            label.Margin = new Thickness(0, 6, 0, 0);
            rows[i].Box.Margin = new Thickness(0, 6, 0, 0);
            Grid.SetRow(label, i);
            Grid.SetRow(rows[i].Box, i);
            Grid.SetColumn(rows[i].Box, 1);
            grid.Children.Add(label);
            grid.Children.Add(rows[i].Box);
        }

        return grid;
    }

    private static StackPanel Buttons(StackPanel panel, Button run)
    {
        var cancel = Kit.Button(Kit.L("Cancel"), () => panel.Visibility = Visibility.Collapsed);
        run.Margin = new Thickness(8, 0, 0, 0);
        var row = Kit.Row(cancel, run);
        row.Margin = new Thickness(0, 12, 0, 0);
        row.HorizontalAlignment = HorizontalAlignment.Left;
        return row;
    }

    private static TextBlock Warning()
    {
        var text = Kit.Caption(string.Empty);
        text.TextWrapping = TextWrapping.Wrap;
        text.SetResourceReference(TextBlock.ForegroundProperty, "WarningBrush");
        text.Visibility = Visibility.Collapsed;
        return text;
    }

    private static void Show(TextBlock text, string? message)
    {
        text.Text = message ?? string.Empty;
        text.Visibility = message is null ? Visibility.Collapsed : Visibility.Visible;
    }

    private static void SetStatus(TextBlock status, string? message, bool warning)
    {
        Show(status, message);
        status.SetResourceReference(TextBlock.ForegroundProperty, warning ? "WarningBrush" : "SecondaryTextBrush");
    }

    /// <summary>Windows Credential Manager behind the profile code's interface.</summary>
    private sealed class CredentialVault : IProfileCredentialStore
    {
        public (string First, string Second)? Load(string service, string account) => CredentialStore.Load(service, account);

        public void Save(string service, string account, string first, string second) => CredentialStore.Save(service, account, first, second);
    }
}
