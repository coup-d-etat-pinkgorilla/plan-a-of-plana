using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Windows.Forms;

internal sealed class SyncResult
{
    internal int ExitCode;
    internal string Output = "";
    internal string Error = "";
}

internal sealed class SyncProgressForm : Form
{
    private readonly string syncScript;
    internal SyncResult Result { get; private set; }

    internal SyncProgressForm(string syncScriptPath)
    {
        syncScript = syncScriptPath;
        Result = new SyncResult { ExitCode = -1 };

        Text = "Plan A of Plana";
        Width = 430;
        Height = 132;
        StartPosition = FormStartPosition.CenterScreen;
        FormBorderStyle = FormBorderStyle.FixedDialog;
        MaximizeBox = false;
        MinimizeBox = false;
        ControlBox = false;
        Icon = Program.OwnIcon();

        var label = new Label
        {
            AutoSize = false,
            Dock = DockStyle.Top,
            Height = 52,
            Padding = new Padding(18, 18, 18, 0),
            Text = "최신 변경 사항을 확인하고 있습니다...",
        };
        var progress = new ProgressBar
        {
            Dock = DockStyle.Top,
            Height = 18,
            Margin = new Padding(18),
            Style = ProgressBarStyle.Marquee,
            MarqueeAnimationSpeed = 24,
        };

        Controls.Add(progress);
        Controls.Add(label);
    }

    protected override void OnShown(EventArgs e)
    {
        base.OnShown(e);

        var worker = new BackgroundWorker();
        worker.DoWork += delegate(object sender, DoWorkEventArgs args)
        {
            args.Result = Program.RunSync(syncScript);
        };
        worker.RunWorkerCompleted += delegate(object sender, RunWorkerCompletedEventArgs args)
        {
            if (args.Error != null)
            {
                Result = new SyncResult
                {
                    ExitCode = -1,
                    Error = args.Error.ToString(),
                };
            }
            else
            {
                Result = (SyncResult)args.Result;
            }
            Close();
        };
        worker.RunWorkerAsync();
    }
}

/// AW-50: shown while an update check, download or install takes longer than a moment. It closes itself when the
/// updater finishes and cannot be closed before that (an install must not be cut off).
internal sealed class UpdateProgressForm : Form
{
    private readonly WaitHandle finished;
    private readonly Func<string> status;
    private readonly Label label;
    private readonly System.Windows.Forms.Timer timer;

    internal UpdateProgressForm(WaitHandle finishedSignal, Func<string> currentStatus)
    {
        finished = finishedSignal;
        status = currentStatus;

        Text = "Plan A of Plana";
        Width = 460;
        Height = 150;
        StartPosition = FormStartPosition.CenterScreen;
        FormBorderStyle = FormBorderStyle.FixedDialog;
        MaximizeBox = false;
        MinimizeBox = false;
        ControlBox = false;
        Icon = Program.OwnIcon();

        label = new Label
        {
            AutoSize = false,
            Dock = DockStyle.Top,
            Height = 66,
            Padding = new Padding(18, 18, 18, 0),
            Text = status(),
        };
        var progress = new ProgressBar
        {
            Dock = DockStyle.Top,
            Height = 18,
            Margin = new Padding(18),
            Style = ProgressBarStyle.Marquee,
            MarqueeAnimationSpeed = 24,
        };

        Controls.Add(progress);
        Controls.Add(label);

        timer = new System.Windows.Forms.Timer { Interval = 150 };
        timer.Tick += delegate { Poll(); };
    }

    protected override void OnShown(EventArgs e)
    {
        base.OnShown(e);
        timer.Start();
        Poll();
    }

    private void Poll()
    {
        if (finished.WaitOne(0))
        {
            timer.Stop();
            Close();
            return;
        }
        string text = status();
        if (label.Text != text) label.Text = text;
    }

    protected override void OnFormClosing(FormClosingEventArgs e)
    {
        if (!finished.WaitOne(0)) e.Cancel = true;
        base.OnFormClosing(e);
    }

    protected override void Dispose(bool disposing)
    {
        if (disposing) timer.Dispose();
        base.Dispose(disposing);
    }
}

internal static class Program
{
    [STAThread]
    private static void Main()
    {
        bool ownsMutex;
        using (var launcherMutex = new Mutex(true, "Local\\BAPlannerV7ReleaseLauncher", out ownsMutex))
        {
            if (!ownsMutex)
            {
                return;
            }

            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);

            string rootDirectory = AppDomain.CurrentDomain.BaseDirectory;
            string syncScript = Path.Combine(
                rootDirectory,
                "frontend",
                "tool",
                "sync_windows_release.ps1"
            );
            string executablePath = Path.Combine(
                rootDirectory,
                "release",
                "ba_planner_v7.exe"
            );

            if (!File.Exists(syncScript))
            {
                executablePath = Path.Combine(rootDirectory, "app", "ba_planner_v7.exe");
                RunningApp running = DistributionAppState(executablePath);
                if (running == RunningApp.Same) return;
                // AW-49: a same-named process whose location cannot be read is not taken for this install. Say so,
                // and if the user still opens the app, leave the update alone (it must not swap a running app).
                bool checkUpdates = running == RunningApp.None;
                if (!checkUpdates && MessageBox.Show(
                        LauncherChecks.UnknownRunningMessage,
                        "Plan A of Plana",
                        MessageBoxButtons.YesNo,
                        MessageBoxIcon.Question
                    ) != DialogResult.Yes) return;
                if (!VcRuntimeReady()) return;
                string userOverride = Environment.GetEnvironmentVariable("BA_PLANNER_USER_DIR");
                string userRoot = String.IsNullOrEmpty(userOverride)
                    ? Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "BA Planner", "v7")
                    : userOverride;
                // AW-56: a user folder inside app/ is deleted by the next app update; refuse before anything runs.
                string userRootProblem = LauncherChecks.UserRootProblem(
                    rootDirectory,
                    userRoot,
                    userOverride,
                    Environment.GetEnvironmentVariable("BA_PLANNER_STORAGE_ROOT")
                );
                if (userRootProblem != null)
                {
                    MessageBox.Show(userRootProblem, "Plan A of Plana", MessageBoxButtons.OK, MessageBoxIcon.Error);
                    return;
                }
                // R7 (EV 12-07 21:24 · ㉕-c): say what this launcher can do — every start, before the update and the
                // app (the app it opens inherits the environment; update\launcher.json keeps it for later starts).
                LauncherInfo.Publish(Path.Combine(userRoot, "update"), !String.IsNullOrEmpty(userOverride));
                // AW-30: only a folder the user chose may be created here; the default user folder is set up by the backend.
                // AW-18: an app a failed recovery could not verify is not opened — also when the update is left alone (⑭).
                bool launchable = checkUpdates
                    ? UpdateWithProgress(
                        rootDirectory,
                        Path.Combine(userRoot, "update"),
                        !String.IsNullOrEmpty(userOverride)
                    )
                    : DistributionUpdater.LaunchableWithoutUpdate(rootDirectory);
                if (!launchable)
                {
                    MessageBox.Show(
                        LauncherChecks.RecoveryBlockedMessage,
                        "Plan A of Plana",
                        MessageBoxButtons.OK,
                        MessageBoxIcon.Error
                    );
                    return;
                }
            }

            if (File.Exists(syncScript))
            {
                SyncResult result;
                using (var progressForm = new SyncProgressForm(syncScript))
                {
                    Application.Run(progressForm);
                    result = progressForm.Result;
                }

                if (result.ExitCode != 0)
                {
                    string details = string.IsNullOrWhiteSpace(result.Error)
                        ? result.Output
                        : result.Error;
                    DialogResult choice = MessageBox.Show(
                        "최신 Release 빌드를 만들지 못했습니다.\n\n"
                            + details.Trim()
                            + "\n\n기존 빌드를 실행하시겠습니까?",
                        "Plan A of Plana",
                        MessageBoxButtons.YesNo,
                        MessageBoxIcon.Warning
                    );
                    if (choice != DialogResult.Yes)
                    {
                        return;
                    }
                }
            }

            if (!File.Exists(executablePath))
            {
                MessageBox.Show(
                    File.Exists(syncScript)
                        ? "실행에 필요한 release 폴더가 없습니다.\nfrontend\\tool\\build_windows_release.ps1을 실행해 주세요."
                        : "실행에 필요한 app 폴더가 없습니다.\n받은 압축 파일을 새 폴더에 모두 풀고 다시 실행해 주세요.",
                    "Plan A of Plana",
                    MessageBoxButtons.OK,
                    MessageBoxIcon.Error
                );
                return;
            }

            // EV 9: after any update — a new app/ may bring the file back.
            if (!File.Exists(syncScript) &&
                !File.Exists(Path.Combine(rootDirectory, LauncherChecks.EnginePythonRelative)))
            {
                MessageBox.Show(
                    LauncherChecks.MissingEngineMessage,
                    "Plan A of Plana",
                    MessageBoxButtons.OK,
                    MessageBoxIcon.Error
                );
                return;
            }

            // EV 12-07 00:22 1-1: a refused start ends here with a message, not with an unhandled Windows error.
            try
            {
                Process.Start(
                    new ProcessStartInfo
                    {
                        FileName = executablePath,
                        WorkingDirectory = Path.GetDirectoryName(executablePath),
                        UseShellExecute = true,
                    }
                );
            }
            catch (Exception)
            {
                MessageBox.Show(
                    LauncherChecks.LaunchFailedMessage,
                    "Plan A of Plana",
                    MessageBoxButtons.OK,
                    MessageBoxIcon.Warning
                );
            }
        }
    }

    /// U6 (EV 12-08 03:48 · ㉕-c): the launcher's windows show its own icon — the app logo compiled into the launcher
    /// with /win32icon (compile_release_launcher.ps1) — where a dialog frame shows none unless one is set. If it
    /// cannot be read the window keeps the default; the start never fails over it.
    internal static System.Drawing.Icon OwnIcon()
    {
        try { return System.Drawing.Icon.ExtractAssociatedIcon(Application.ExecutablePath); }
        catch (Exception) { return null; }
    }

    private static volatile string updatePhase = "checking";
    private static long updateReceived;
    private static long updateTotal;

    /// AW-50: the update runs on a worker thread; if it is not done within a moment a progress window shows what it
    /// is doing until it ends. Returns TryUpdate's launchable (AW-18).
    private static bool UpdateWithProgress(string root, string preferencesRoot, bool mayCreateUserRoot)
    {
        DistributionUpdater.PhaseChanged = delegate(string phase)
        {
            Interlocked.Exchange(ref updateReceived, 0);
            Interlocked.Exchange(ref updateTotal, 0);
            updatePhase = phase;
        };
        DistributionUpdater.BytesReceived = delegate(long received, long total)
        {
            Interlocked.Exchange(ref updateReceived, received);
            Interlocked.Exchange(ref updateTotal, total);
        };
        bool launchable = false;
        using (var finished = new ManualResetEvent(false))
        {
            var worker = new Thread(delegate()
            {
                try
                {
                    try
                    {
                        DistributionUpdater.TryUpdate(root, preferencesRoot, mayCreateUserRoot, out launchable);
                    }
                    catch (Exception)
                    {
                        launchable = DistributionUpdater.AppLaunchable(root);
                    }
                    // CM 12-07 10:40: the portrait pack the user asked for in Settings — its own request, after the update.
                    // R6 (㉕-c): which pack comes from this install's app channel file (after the update replaced it).
                    try
                    {
                        PortraitPack.TryFetch(root, Path.GetDirectoryName(preferencesRoot), preferencesRoot);
                    }
                    catch (Exception)
                    {
                    }
                }
                finally
                {
                    finished.Set();
                }
            });
            worker.Start();
            if (!finished.WaitOne(LauncherChecks.ProgressDelayMilliseconds))
            {
                using (var form = new UpdateProgressForm(finished, delegate
                {
                    return LauncherChecks.ProgressText(
                        updatePhase,
                        Interlocked.Read(ref updateReceived),
                        Interlocked.Read(ref updateTotal)
                    );
                }))
                {
                    Application.Run(form);
                }
            }
            worker.Join();
        }
        return launchable;
    }

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern IntPtr LoadLibraryExW(string name, IntPtr file, uint flags);

    [DllImport("kernel32.dll")]
    private static extern bool FreeLibrary(IntPtr module);

    private const uint LoadLibrarySearchSystem32 = 0x00000800;

    /// AW-22: look the three VC++ runtime DLLs up in System32 only (the place the installer puts them). Missing ->
    /// one message with the package name and Microsoft's download, then stop before the app fails without a word.
    private static bool VcRuntimeReady()
    {
        var missing = VcRuntimeCheck.Missing(name =>
        {
            IntPtr module = LoadLibraryExW(name, IntPtr.Zero, LoadLibrarySearchSystem32);
            if (module == IntPtr.Zero) return false;
            FreeLibrary(module);
            return true;
        });
        if (missing.Count == 0) return true;
        DialogResult choice = MessageBox.Show(
            VcRuntimeCheck.Message(missing),
            "Plan A of Plana",
            MessageBoxButtons.YesNo,
            MessageBoxIcon.Warning
        );
        if (choice == DialogResult.Yes)
        {
            try { Process.Start(new ProcessStartInfo { FileName = VcRuntimeCheck.DownloadUrl, UseShellExecute = true }); }
            catch (Win32Exception) { }
        }
        return false;
    }

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern IntPtr OpenProcess(uint access, bool inheritHandle, int processId);

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern bool QueryFullProcessImageNameW(IntPtr process, uint flags, StringBuilder name, ref int size);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool CloseHandle(IntPtr handle);

    private const uint ProcessQueryLimitedInformation = 0x1000;

    /// AW-49: the decision is LauncherChecks.Classify; this only supplies one path reader per same-named process.
    private static RunningApp DistributionAppState(string executablePath)
    {
        Process[] processes;
        try { processes = Process.GetProcessesByName("ba_planner_v7"); }
        catch (Exception) { return RunningApp.Unknown; }
        try
        {
            var readers = new List<Func<string>>();
            foreach (Process process in processes)
            {
                Process current = process;
                readers.Add(delegate { return ProcessImagePath(current); });
            }
            return LauncherChecks.Classify(executablePath, readers);
        }
        finally
        {
            foreach (Process process in processes) process.Dispose();
        }
    }

    /// Limited query access is granted for most processes, elevated ones included, where MainModule is denied.
    private static string ProcessImagePath(Process process)
    {
        IntPtr handle = OpenProcess(ProcessQueryLimitedInformation, false, process.Id);
        if (handle != IntPtr.Zero)
        {
            try
            {
                var name = new StringBuilder(32768);
                int size = name.Capacity;
                if (QueryFullProcessImageNameW(handle, 0, name, ref size)) return name.ToString(0, size);
            }
            finally
            {
                CloseHandle(handle);
            }
        }
        return process.MainModule.FileName;
    }

    internal static SyncResult RunSync(string syncScript)
    {
        var startInfo = new ProcessStartInfo
        {
            FileName = "powershell.exe",
            Arguments = "-NoProfile -ExecutionPolicy Bypass -File \"" + syncScript + "\"",
            WorkingDirectory = Path.GetDirectoryName(syncScript),
            UseShellExecute = false,
            CreateNoWindow = true,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
        };

        using (Process process = Process.Start(startInfo))
        {
            string output = process.StandardOutput.ReadToEnd();
            string error = process.StandardError.ReadToEnd();
            process.WaitForExit();
            return new SyncResult
            {
                ExitCode = process.ExitCode,
                Output = output,
                Error = error,
            };
        }
    }
}
