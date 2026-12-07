// Copyright (C) 2026 Rana GmbH — GPLv3. See LICENSE at the repository root.

using System.Windows.Automation;

namespace NetFluss.App;

/// <summary>
/// Tracks how far the taskbar's own buttons reach, so the overlay can step aside before they
/// run underneath it.
///
/// <para>Windows 11 lays its task buttons out right up to the notification area and knows
/// nothing of a window placed over the taskbar: with labels shown and enough windows open,
/// the last button slides under the meter and the two are drawn on top of each other. There
/// is no API to reserve that space — the DeskBand API that did is gone — so the only option
/// is to notice and get out of the way.</para>
///
/// <para>The Windows 11 taskbar is XAML without a window per button, but it exposes every
/// button to UI Automation as <c>Taskbar.TaskListButtonAutomationPeer</c> with its bounds.
/// That is read-only and the same interface screen readers use, so it needs no injection
/// into Explorer. On Windows 10 the buttons are not exposed that way, nothing is found, and
/// the overlay simply behaves as it always has.</para>
///
/// <para>The query crosses into Explorer and takes milliseconds, so it runs on the thread
/// pool — UI Automation clients belong on MTA threads anyway — and never on the UI thread.
/// Every failure, from a restarting Explorer to a future taskbar that renames its peers,
/// reads as "not known", which leaves the overlay where it is.</para>
/// </summary>
internal sealed class TaskbarCrowding
{
    private const string TaskButtonClass = "Taskbar.TaskListButtonAutomationPeer";

    private static readonly Condition TaskButtons =
        new PropertyCondition(AutomationElement.ClassNameProperty, TaskButtonClass);

    private readonly Action _changed;
    private int _probing;
    private int _buttonsRight = Unknown;

    private const int Unknown = int.MinValue;

    /// <param name="changed">Called on a pool thread when the reach of the buttons changes.</param>
    internal TaskbarCrowding(Action changed) => _changed = changed;

    /// <summary>
    /// The right edge of the rightmost task button, in physical screen pixels, from the
    /// last completed probe — or null when it is not known.
    /// </summary>
    internal int? ButtonsRight
    {
        get
        {
            var value = Volatile.Read(ref _buttonsRight);
            return value == Unknown ? null : value;
        }
    }

    /// <summary>Starts a probe unless one is already running. Returns at once.</summary>
    internal void Probe()
    {
        if (Interlocked.Exchange(ref _probing, 1) == 1)
        {
            return;
        }

        _ = Task.Run(() =>
        {
            try
            {
                var right = Measure() ?? Unknown;
                if (Interlocked.Exchange(ref _buttonsRight, right) != right)
                {
                    _changed();
                }
            }
            finally
            {
                Volatile.Write(ref _probing, 0);
            }
        });
    }

    private static int? Measure()
    {
        try
        {
            var taskbar = TaskbarAnchor.FindTaskbar();
            if (taskbar == nint.Zero)
            {
                return null;
            }

            var root = AutomationElement.FromHandle(taskbar);

            // Fetched in one round trip with the bounds already cached, rather than one
            // cross-process call per button for its rectangle.
            var cache = new CacheRequest
            {
                AutomationElementMode = AutomationElementMode.None,
                TreeScope = TreeScope.Element,
            };
            cache.Add(AutomationElement.BoundingRectangleProperty);

            AutomationElementCollection buttons;
            using (cache.Activate())
            {
                buttons = root.FindAll(TreeScope.Descendants, TaskButtons);
            }

            int? right = null;
            foreach (AutomationElement button in buttons)
            {
                var bounds = button.Cached.BoundingRectangle;
                if (bounds.IsEmpty || bounds.Width <= 0)
                {
                    continue;
                }

                var edge = (int)Math.Ceiling(bounds.Right);
                right = right is { } r ? Math.Max(r, edge) : edge;
            }

            return right;
        }
        catch (Exception)
        {
            // ElementNotAvailableException while Explorer restarts, COMException or a timeout
            // from a busy shell — none of them is a reason to move the meter.
            return null;
        }
    }
}
