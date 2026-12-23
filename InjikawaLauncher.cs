using System;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Threading;
using System.Windows.Forms;

[assembly: AssemblyTitle("Injikawa")]
[assembly: AssemblyProduct("Injikawa")]
[assembly: AssemblyVersion("1.0.0.0")]

internal static class InjikawaLauncher
{
    private const string WidgetMutex = @"Local\Injikawa.Desktop";
    private static readonly string[] Payload = {
        "Injikawa.ps1", "LocalModel.ps1", "Tasks.ps1", "ChatTasks.ps1",
        "WindowsControls.ps1", "CodexBridge.ps1", "Schedule.ps1", "Pomodoro.ps1", "GoogleCalendar.ps1"
    };

    [STAThread]
    private static int Main(string[] args)
    {
        bool verify = args.Length == 1 && args[0] == "--verify";
        try
        {
            if (verify)
            {
                string testFolder = Path.Combine(Path.GetTempPath(), "Injikawa-check-" + Guid.NewGuid().ToString("N"));
                try
                {
                    WritePayload(testFolder);
                    StartWidget(testFolder, true);
                }
                finally
                {
                    if (Directory.Exists(testFolder))
                    {
                        foreach (string file in Payload) File.Delete(Path.Combine(testFolder, file));
                        Directory.Delete(testFolder);
                    }
                }
                return 0;
            }

            using (var launcherLock = new Mutex(false, @"Local\Injikawa.Exe.Launch"))
            {
                if (!TakeLauncherLock(launcherLock))
                    throw new InvalidOperationException("Another copy of Injikawa is still starting.");
                try
                {
                    if (ShowExistingWidget()) return 0;
                    string installFolder = Path.Combine(
                        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Injikawa");
                    WritePayload(installFolder);
                    StartWidget(installFolder, false);
                }
                finally { launcherLock.ReleaseMutex(); }
            }
            return 0;
        }
        catch (Exception error)
        {
            if (verify) Console.Error.WriteLine(error.Message);
            else MessageBox.Show(error.Message, "Injikawa", MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        }
    }

    private static bool TakeLauncherLock(Mutex launcherLock)
    {
        try { return launcherLock.WaitOne(TimeSpan.FromSeconds(20)); }
        catch (AbandonedMutexException) { return true; }
    }

    private static bool ShowExistingWidget()
    {
        try
        {
            using (Mutex.OpenExisting(WidgetMutex))
            using (var show = EventWaitHandle.OpenExisting(WidgetMutex + ".Show"))
                return show.Set();
        }
        catch (WaitHandleCannotBeOpenedException) { return false; }
    }

    private static void WritePayload(string folder)
    {
        Directory.CreateDirectory(folder);
        var assembly = Assembly.GetExecutingAssembly();
        foreach (string filename in Payload)
        {
            string target = Path.Combine(folder, filename);
            string temp = target + "." + Guid.NewGuid().ToString("N") + ".tmp";
            try
            {
                using (var source = assembly.GetManifestResourceStream(filename))
                {
                    if (source == null) throw new InvalidOperationException("Missing bundled file: " + filename);
                    using (var output = File.Create(temp)) source.CopyTo(output);
                }
                if (File.Exists(target)) File.Replace(temp, target, null);
                else File.Move(temp, target);
            }
            finally
            {
                if (File.Exists(temp)) File.Delete(temp);
            }
        }
    }

    private static void StartWidget(string folder, bool verify)
    {
        string engine = Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0\powershell.exe");
        if (!File.Exists(engine)) throw new InvalidOperationException("Windows PowerShell 5.1 is required.");
        string readyName = @"Local\Injikawa.Ready." + Guid.NewGuid().ToString("N");
        using (var ready = new EventWaitHandle(false, EventResetMode.ManualReset, readyName))
        {
            var info = new ProcessStartInfo(engine);
            info.Arguments = "-NoLogo -NoProfile -STA -File \"" + Path.Combine(folder, "Injikawa.ps1") +
                "\"" + (verify ? " -VerifyStartup" : " -OpenOnStart");
            info.WorkingDirectory = folder;
            info.UseShellExecute = false;
            info.CreateNoWindow = true;
            if (!verify) info.EnvironmentVariables["INJIKAWA_START_READY"] = readyName;
            info.RedirectStandardError = verify;

            using (var process = Process.Start(info))
            {
                if (process == null) throw new InvalidOperationException("Could not start Injikawa.");
                if (verify)
                {
                    var errors = process.StandardError.ReadToEndAsync();
                    if (!process.WaitForExit(15000))
                    {
                        process.Kill();
                        process.WaitForExit();
                        throw new InvalidOperationException("Injikawa startup verification timed out.");
                    }
                    if (process.ExitCode != 0)
                        throw new InvalidOperationException(errors.GetAwaiter().GetResult());
                    return;
                }
                var wait = Stopwatch.StartNew();
                while (wait.ElapsedMilliseconds < 15000)
                {
                    if (ready.WaitOne(100)) return;
                    if (process.HasExited)
                        throw new InvalidOperationException("Injikawa closed before its window opened. Check Windows script policy or run Launch.cmd --diagnose from the source folder.");
                }
                throw new InvalidOperationException("Injikawa did not open within 15 seconds.");
            }
        }
    }
}
