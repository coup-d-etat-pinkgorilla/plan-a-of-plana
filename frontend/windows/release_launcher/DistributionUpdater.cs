using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Net;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using System.Web.Script.Serialization;

// Kept outside app/: no Python/Flutter process is needed while app/ is swapped.
/// AW-22: the Flutter app, its file-picker plugin and two bundled Python extensions (astc_encoder) import these by exact
/// name; the ZIP does not carry them. The launcher is .NET Framework, so it can check before the app fails silently.
internal static class VcRuntimeCheck
{
    internal static readonly string[] Required = { "MSVCP140.dll", "VCRUNTIME140.dll", "VCRUNTIME140_1.dll" };
    internal const string DownloadUrl = "https://aka.ms/vs/17/release/vc_redist.x64.exe";

    internal static List<string> Missing(Func<string, bool> loadable)
    {
        var missing = new List<string>();
        foreach (string name in Required) if (!loadable(name)) missing.Add(name);
        return missing;
    }

    internal static string Message(List<string> missing)
    {
        return "Plan A of Plana를 열려면 Microsoft Visual C++ 재배포 패키지(x64)가 필요합니다.\n\n"
            + "이 PC에 없는 파일: " + string.Join(", ", missing.ToArray()) + "\n\n"
            + "Microsoft 공식 설치 파일(vc_redist.x64.exe)을 받아 설치한 뒤 다시 실행해 주세요.\n"
            + DownloadUrl + "\n\n"
            + "지금 받는 곳을 열까요?";
    }
}

/// AW-49: what the launcher knows about a running process named like the app.
internal enum RunningApp { None, Same, Unknown }

/// Launcher decisions kept out of Program.cs so the updater harness can run them (Program.cs needs WinForms).
internal static class LauncherChecks
{
    /// AW-50: a check that ends sooner than this opens no window, so the usual launch does not flash one.
    internal const int ProgressDelayMilliseconds = 700;

    /// AW-49: [processPaths] reads the full path of each process named ba_planner_v7. One with this install's path
    /// means the app is already open. A process whose path cannot be read (access denied) is Unknown — never "ours".
    /// A process that ended while it was read (InvalidOperationException) is ignored.
    internal static RunningApp Classify(string executablePath, IEnumerable<Func<string>> processPaths)
    {
        string expected = Path.GetFullPath(executablePath);
        bool unknown = false;
        foreach (Func<string> read in processPaths)
        {
            string path;
            try { path = read(); }
            catch (InvalidOperationException) { continue; }
            catch (Exception) { unknown = true; continue; }
            if (String.IsNullOrEmpty(path)) { unknown = true; continue; }
            try
            {
                if (String.Equals(Path.GetFullPath(path), expected, StringComparison.OrdinalIgnoreCase)) return RunningApp.Same;
            }
            catch (Exception) { unknown = true; }
        }
        return unknown ? RunningApp.Unknown : RunningApp.None;
    }

    internal const string UnknownRunningMessage =
        "이름이 같은 프로그램(ba_planner_v7)이 실행 중이지만, 권한 때문에 그 위치를 확인할 수 없습니다.\n\n"
        + "Plan A of Plana가 이미 열려 있다면 그 창을 사용해 주세요.\n"
        + "그래도 지금 여시겠습니까? 이번 실행에서는 업데이트를 확인하지 않습니다.";

    /// EV 9 (CM 12-04 14:00): the app starts its engine only from the bundled Python (no installed Python is tried in
    /// a distribution). When an antivirus or a partial unzip removed it, the launcher says so instead of opening an app
    /// whose engine never starts.
    internal const string EnginePythonRelative = @"app\backend\.venv\Scripts\python.exe";
    internal const string MissingEngineMessage =
        "계산 엔진 파일(" + EnginePythonRelative + ")이 없어 Plan A of Plana를 열지 않았습니다.\n\n"
        + "백신 프로그램이 파일을 격리했거나 압축을 덜 푼 경우입니다.\n"
        + "받은 압축 파일을 새 폴더에 모두 풀고, 그 폴더의 런처로 다시 실행해 주세요.\n"
        + "계정과 프로필은 앱 폴더 밖의 사용자 폴더에 있어 그대로 남습니다.";

    /// AW-18: shown instead of opening an app that a failed recovery could not verify.
    internal const string RecoveryBlockedMessage =
        "지난 업데이트를 마무리하지 못했고, 앱 파일도 확인되지 않아 Plan A of Plana를 열지 않았습니다.\n\n"
        + "확인되지 않은 파일로 열면 자료를 잘못 읽을 수 있습니다.\n"
        + "받은 압축 파일을 새 폴더에 모두 풀고, 그 폴더의 런처로 다시 실행해 주세요.\n"
        + "계정과 프로필은 앱 폴더 밖의 사용자 폴더에 있어 그대로 남습니다.";

    /// EV 12-07 00:22 1-1: the app can still be refused after the launcher ran — "Do not run" in a second Windows
    /// security window (a ZIP unpacked with "Extract all") or a security program. Say so instead of ending with an
    /// unhandled Windows error.
    internal const string LaunchFailedMessage =
        "Plan A of Plana 앱을 열지 못했습니다.\n\n"
        + "Windows 보안 창에서 '실행 안 함'을 눌렀거나, 보안 프로그램이 앱 실행 파일을 막았을 수 있습니다.\n"
        + "런처를 다시 실행하고, 보안 창이 뜨면 '추가 정보'를 누른 뒤 '실행'을 눌러 주세요.\n"
        + "계정과 프로필은 앱 폴더 밖의 사용자 폴더에 있어 그대로 남습니다.";

    /// AW-50: the progress window's text for the updater's current phase.
    internal static string ProgressText(string phase, long received, long total)
    {
        string head;
        if (phase == "recovering") head = "지난 업데이트를 마무리하고 있습니다...";
        else if (phase == "downloading")
        {
            head = "업데이트를 내려받고 있습니다...";
            if (received > 0 && total > 0) head += " " + Megabytes(received) + " / " + Megabytes(total) + " MB";
            else if (received > 0) head += " " + Megabytes(received) + " MB";
        }
        else if (phase == "installing") head = "업데이트를 설치하고 있습니다...";
        else if (phase == "portraits") head = "일본 서버 선행 학생 초상을 내려받고 있습니다...";
        else head = "업데이트를 확인하고 있습니다...";
        return head + "\n끝나면 Plan A of Plana가 열립니다. 창을 닫지 말고 기다려 주세요.";
    }

    private static string Megabytes(long bytes)
    {
        return (bytes / 1048576.0).ToString("0.0", CultureInfo.InvariantCulture);
    }

    /// AW-56: null when the user folder is safe; otherwise the message to show instead of starting.
    /// An app update replaces app/ as a whole (app-staging, app-previous and app-rejected-* are its working names),
    /// so a user folder or account store inside one of them is deleted by the next app update. A path that is not
    /// fully qualified is refused too: the launcher, Flutter (working folder app/) and the backend (app/backend)
    /// resolve it against different folders, and the backend's lands inside app/.
    /// ⑮: the rule is contracts/startup-user-data-v1.md "User data location in a distribution"; the backend
    /// (runtime_paths.user_data_location_problem) applies the same rule to the same shared cases
    /// (backend/tests/fixtures/user_data_location/cases-v1.json). Folders are judged by their actual location.
    internal static string UserRootProblem(string installRoot, string userRoot, string userOverride, string storageOverride)
    {
        string problem = PathProblem("환경 변수 BA_PLANNER_USER_DIR", userOverride, installRoot);
        if (problem == null) problem = PathProblem("환경 변수 BA_PLANNER_STORAGE_ROOT", storageOverride, installRoot);
        if (problem == null && String.IsNullOrEmpty(userOverride)) problem = PathProblem("사용자 폴더", userRoot, installRoot);
        // The account store defaults to repository inside the user folder; a junction there can lead into app/.
        string user = String.IsNullOrEmpty(userOverride) ? userRoot : userOverride;
        if (problem == null && String.IsNullOrEmpty(storageOverride) && !String.IsNullOrEmpty(user))
            problem = PathProblem("계정 저장 위치(사용자 폴더의 repository)", Path.Combine(user, "repository"), installRoot);
        return problem;
    }

    /// The actual location of a path: \\?\ removed, . and .. resolved, and the part of the path that exists resolved
    /// through junctions, symbolic links, substituted drives and short names (GetFinalPathNameByHandle); the rest is
    /// appended as written. Same as os.path.realpath in the backend.
    internal static string ActualPath(string value)
    {
        string full = TrimSeparators(Path.GetFullPath(Plain(value.Replace('/', '\\'))));
        string existing = full, rest = "";
        while (existing != null)
        {
            if (Directory.Exists(existing) || File.Exists(existing))
            {
                string final = FinalPath.Of(existing);
                if (final == null) break;
                final = TrimSeparators(Plain(final));
                return rest.Length == 0 ? final : final + "\\" + rest;
            }
            string parent = Path.GetDirectoryName(existing);
            if (parent == null) break;
            string name = Path.GetFileName(existing);
            rest = rest.Length == 0 ? name : name + "\\" + rest;
            existing = TrimSeparators(parent);
        }
        return full;
    }

    private static string Plain(string path)
    {
        if (path.StartsWith(@"\\?\UNC\", StringComparison.OrdinalIgnoreCase)) return @"\\" + path.Substring(8);
        if (path.StartsWith(@"\\?\") || path.StartsWith(@"\\.\")) return path.Substring(4);
        return path;
    }

    private static string TrimSeparators(string path)
    {
        // Keep a drive root ("C:\") whole: "C:" alone means the current folder on that drive.
        while (path.Length > 3 && (path.EndsWith("\\") || path.EndsWith("/"))) path = path.Substring(0, path.Length - 1);
        return path;
    }

    private static class FinalPath
    {
        [System.Runtime.InteropServices.DllImport("kernel32.dll", CharSet = System.Runtime.InteropServices.CharSet.Unicode, SetLastError = true)]
        private static extern Microsoft.Win32.SafeHandles.SafeFileHandle CreateFileW(string name, uint access, uint share,
            IntPtr security, uint disposition, uint flags, IntPtr template);

        [System.Runtime.InteropServices.DllImport("kernel32.dll", CharSet = System.Runtime.InteropServices.CharSet.Unicode, SetLastError = true)]
        private static extern uint GetFinalPathNameByHandleW(Microsoft.Win32.SafeHandles.SafeFileHandle handle,
            StringBuilder buffer, uint size, uint flags);

        private const uint FileReadAttributes = 0x80, ShareAll = 0x7, OpenExisting = 3, BackupSemantics = 0x02000000;

        /// The final path of an existing file or folder (\\?\ form), or null when it cannot be opened.
        internal static string Of(string path)
        {
            using (var handle = CreateFileW(path, FileReadAttributes, ShareAll, IntPtr.Zero, OpenExisting, BackupSemantics, IntPtr.Zero))
            {
                if (handle.IsInvalid) return null;
                var buffer = new StringBuilder(1024);
                uint length = GetFinalPathNameByHandleW(handle, buffer, (uint)buffer.Capacity, 0);
                if (length > buffer.Capacity)
                {
                    buffer = new StringBuilder((int)length + 1);
                    length = GetFinalPathNameByHandleW(handle, buffer, (uint)buffer.Capacity, 0);
                }
                return length == 0 || length > buffer.Capacity ? null : buffer.ToString(0, (int)length);
            }
        }
    }

    private const string MoveAdvice =
        "앱 폴더 밖의 전체 경로(예: D:\\BA Planner 자료)로 바꾼 뒤 다시 실행해 주세요.\n"
        + "그 위치에 이미 계정·프로필이 있다면 먼저 새 위치로 옮겨 주세요.";

    private static string PathProblem(string label, string value, string installRoot)
    {
        if (String.IsNullOrEmpty(value)) return null;
        if (!FullyQualified(value))
            return label + "의 값이 드라이브부터 시작하는 전체 경로가 아닙니다: " + value + "\n\n"
                + "이런 경로는 앱 안쪽 폴더로 해석되어 앱 업데이트 때 계정과 프로필이 지워질 수 있으므로 시작하지 않습니다.\n"
                + MoveAdvice;
        string full, root;
        try
        {
            full = ActualPath(value);
            root = ActualPath(installRoot);
        }
        catch (Exception)
        {
            return label + "의 경로를 읽을 수 없습니다: " + value + "\n\n" + MoveAdvice;
        }
        string prefix = root.EndsWith("\\") ? root : root + "\\";
        if (!full.StartsWith(prefix, StringComparison.OrdinalIgnoreCase)) return null;
        string first = full.Substring(prefix.Length).Split('\\')[0];
        if (String.Equals(first, "app", StringComparison.OrdinalIgnoreCase) ||
            String.Equals(first, "app-staging", StringComparison.OrdinalIgnoreCase) ||
            String.Equals(first, "app-previous", StringComparison.OrdinalIgnoreCase) ||
            first.StartsWith("app-rejected-", StringComparison.OrdinalIgnoreCase))
        {
            // ⑮: name the link when the folder only reaches app/ through a junction or similar.
            string written = TrimSeparators(Path.GetFullPath(Plain(value.Replace('/', '\\'))));
            string shown = String.Equals(written, full, StringComparison.OrdinalIgnoreCase)
                ? full : written + "\n(실제 위치: " + full + ")";
            return label + "이(가) 앱 폴더 안을 가리킵니다: " + shown + "\n\n"
                + "앱 업데이트는 app 폴더를 통째로 바꾸므로 이 안의 계정과 프로필이 지워질 수 있어 시작하지 않습니다.\n"
                + MoveAdvice;
        }
        return null;
    }

    private static bool FullyQualified(string value)
    {
        return Regex.IsMatch(value, @"^[A-Za-z]:[\\/]") || Regex.IsMatch(value, @"^[\\/]{2}[^\\/]");
    }
}

/// CM 12-07 10:40 (11-15 · 11-22 decisions): the JP early-student portrait pack is its own release asset, apart from
/// the app and data updates. It is fetched only when the user asked for it in Settings (portrait_pack.flag, used once
/// like check_now.flag), after the update check. Exactly one pack is accepted — the size and SHA-256 below are the ones
/// the backend reads (backend/core/jp_portrait_supplement.py) — and it goes to the user folder, never into app/.
/// The default user folder is not created here (AW-30); links on the way are refused (the backend refuses them too).
/// R6 (㉕-c): the pack itself (address, size, SHA-256, file name) comes from the app's channel file when it names one.
internal static class PortraitPack
{
    internal const string FlagName = "portrait_pack.flag";
    internal const string ResultName = "portrait_pack_last_result.json";
    internal const string Url =
        "https://github.com/coup-d-etat-pinkgorilla/plan-a-of-plana/releases/download/jp-portrait-pack-1/jp-portrait-eleven.zip";
    internal const string Relative = @"ui-assets\packs\jp-portrait-eleven.zip";
    internal const long Bytes = 675005;
    internal const string Sha256 = "96cef322fc5102643f1e330ff11a480b722791be8811f3fa570ac0d84a4b58f1";

    /// R6 (EV 12-07 21:24 · ㉕-c): the launcher is never replaced by an app update, so the pack it fetches is read from
    /// the app's channel file (DistributionUpdater.PortraitFeedOf — optional object "portraitPack" {url, bytes, sha256,
    /// file}). Without one the built-in pack above is fetched. Both pass the same filters: HTTPS, 1 to [MaxBytes]
    /// bytes, a 64-hex SHA-256, a plain lower-case .zip name placed under ui-assets\packs.
    internal const string ChannelKey = "portraitPack";
    internal const long MaxBytes = 33554432;
    internal const string BuiltInFileName = "jp-portrait-eleven.zip";

    internal static PortraitFeed BuiltIn()
    {
        return new PortraitFeed { Url = Url, Bytes = Bytes, Sha256 = Sha256, FileName = BuiltInFileName };
    }

    /// null when nothing was asked; otherwise the outcome also written to the result file
    /// ("installed", "present" = already there, "failed"). The built-in pack only (the ㉕-a call).
    internal static string TryFetch(string userRoot, string preferencesRoot)
    {
        return TryFetch(null, userRoot, preferencesRoot);
    }

    /// [installRoot] is the folder that holds app\ (its channel file names the pack); null = the built-in pack.
    /// R2 (EV 12-07 18:52 · ㉕-c): a failure also records "reason" — "none" (the pack is not published: 404),
    /// "connection", "mismatch" (other size or bytes), "save" (user folder missing, a link on the way, or the write
    /// failed) or "channel" (the app's portraitPack entry is malformed). Apps before ㉕-c read only "outcome".
    internal static string TryFetch(string installRoot, string userRoot, string preferencesRoot)
    {
        string flag = Path.Combine(preferencesRoot, FlagName);
        if (!File.Exists(flag)) return null;
        string outcome, reason;
        try { outcome = Fetch(installRoot, userRoot, out reason); }
        catch (Exception) { outcome = "failed"; reason = "save"; }
        try { File.Delete(flag); } catch (Exception) { }
        try { WriteResult(preferencesRoot, outcome, outcome == "failed" ? reason : null); } catch (Exception) { }
        return outcome;
    }

    private static string Fetch(string installRoot, string userRoot, out string reason)
    {
        reason = "channel";
        PortraitFeed feed;
        try { feed = DistributionUpdater.PortraitFeedOf(installRoot); }
        catch (Exception) { return "failed"; }
        reason = "save";
        if (!Directory.Exists(userRoot)) return "failed";
        string relative = feed.Relative;
        string target = Path.Combine(userRoot, relative);
        NoLinks(userRoot, relative);
        if (Matches(target, feed)) return "present";
        DistributionUpdater.PhaseChanged("portraits");
        byte[] raw;
        try { raw = DistributionUpdater.Fetch(feed.Url); }
        catch (Exception error)
        {
            reason = NotPublished(error) ? "none" : "connection";
            return "failed";
        }
        if (raw.LongLength != feed.Bytes || DistributionUpdater.Sha(raw) != feed.Sha256)
        {
            reason = "mismatch";
            return "failed";
        }
        reason = "save";
        Directory.CreateDirectory(Path.GetDirectoryName(target));
        NoLinks(userRoot, relative);
        string temp = target + ".part";
        File.WriteAllBytes(temp, raw);
        if (File.Exists(target)) File.Replace(temp, target, null);
        else File.Move(temp, target);
        return Matches(target, feed) ? "installed" : "failed";
    }

    /// R2: GitHub answers 404 for a release asset that is not uploaded yet (the test harness throws
    /// FileNotFoundException for the same case).
    private static bool NotPublished(Exception error)
    {
        if (error is FileNotFoundException) return true;
        var web = error as WebException;
        var response = web == null ? null : web.Response as HttpWebResponse;
        return response != null && response.StatusCode == HttpStatusCode.NotFound;
    }

    private static bool Matches(string path, PortraitFeed feed)
    {
        if (!File.Exists(path)) return false;
        if (new FileInfo(path).Length != feed.Bytes) return false;
        return DistributionUpdater.Sha(File.ReadAllBytes(path)) == feed.Sha256;
    }

    private static void NoLinks(string userRoot, string relative)
    {
        string current = Path.GetFullPath(userRoot);
        foreach (string part in relative.Split('\\'))
        {
            if ((File.Exists(current) || Directory.Exists(current)) &&
                (File.GetAttributes(current) & FileAttributes.ReparsePoint) != 0)
                throw new InvalidDataException("linked portrait pack path");
            current = Path.Combine(current, part);
        }
        if ((File.Exists(current) || Directory.Exists(current)) &&
            (File.GetAttributes(current) & FileAttributes.ReparsePoint) != 0)
            throw new InvalidDataException("linked portrait pack path");
    }

    private static void WriteResult(string preferencesRoot, string outcome, string reason)
    {
        string text = "{\"schemaVersion\":1,\"outcome\":\"" + outcome + "\""
            + (reason == null ? "" : ",\"reason\":\"" + reason + "\"") + ",\"checkedAt\":\""
            + DateTime.UtcNow.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'", CultureInfo.InvariantCulture) + "\"}";
        string path = Path.Combine(preferencesRoot, ResultName);
        string temp = path + ".tmp";
        File.WriteAllText(temp, text, new UTF8Encoding(false));
        if (File.Exists(path)) File.Replace(temp, path, null);
        else File.Move(temp, path);
    }
}

/// R6: one pack the launcher may fetch — from the app's channel file or the built-in 11-student pack.
internal sealed class PortraitFeed
{
    internal string Url;
    internal long Bytes;
    internal string Sha256;
    internal string FileName;

    internal string Relative { get { return @"ui-assets\packs\" + FileName; } }
}

/// R7 (EV 12-07 21:24 · ㉕-c): an app update never replaces the launcher, so the app cannot tell from its own version
/// what the launcher beside it can do. Each start of this launcher says so twice: in its own environment, which the
/// app it opens inherits (BA_PLANNER_LAUNCHER — covers a first start before the user folder exists), and in
/// update\launcher.json (later starts). The app turns on launcher-dependent actions (the portrait pack) only when one
/// of them lists the feature. The file is written only where the update result may be written (AW-30: the default
/// user folder is never created here); a failure to write is ignored.
internal static class LauncherInfo
{
    internal const string FileName = "launcher.json";
    internal const string EnvironmentVariable = "BA_PLANNER_LAUNCHER";
    internal static readonly string[] Features = { "portrait_pack", "portrait_pack_reason", "portrait_pack_channel" };

    internal static string Text()
    {
        return "{\"schemaVersion\":1,\"launcherVersion\":\"" + DistributionUpdater.LauncherVersion
            + "\",\"features\":[\"" + String.Join("\",\"", Features) + "\"]}";
    }

    internal static void Publish(string preferencesRoot, bool mayCreateUserRoot)
    {
        string text = Text();
        try { Environment.SetEnvironmentVariable(EnvironmentVariable, text); }
        catch (Exception) { }
        string temp = null;
        try
        {
            string parent = Path.GetDirectoryName(Path.GetFullPath(preferencesRoot));
            if (!mayCreateUserRoot && !Directory.Exists(preferencesRoot) &&
                (parent == null || !DistributionUpdater.UserRootReady(parent))) return;
            string path = Path.Combine(preferencesRoot, FileName);
            if (File.Exists(path) && new FileInfo(path).Length < 4096 &&
                File.ReadAllText(path, new UTF8Encoding(false)) == text) return;
            Directory.CreateDirectory(preferencesRoot);
            if ((File.GetAttributes(preferencesRoot) & FileAttributes.ReparsePoint) != 0) return;
            temp = Path.Combine(preferencesRoot, "launcher-" + Guid.NewGuid().ToString("N") + ".tmp");
            File.WriteAllText(temp, text, new UTF8Encoding(false));
            if (File.Exists(path)) File.Replace(temp, path, null);
            else File.Move(temp, path);
            temp = null;
        }
        catch (Exception) { }
        finally
        {
            try { if (temp != null) File.Delete(temp); }
            catch (Exception) { }
        }
    }
}

internal static class DistributionUpdater
{
    /// R7 (㉕-c): 1.1.0 = this launcher knows LauncherInfo, the portrait pack from the channel file (R6) and the failure
    /// reason (R2). ㉕-a/㉕-b launchers (0.99.1) said 1.0.0 with the built-in pack only; minLauncher stays 1.0.0.
    internal const string LauncherVersion = "1.1.0";
    internal static Func<string, byte[]> Fetch = Download;
    internal static Action BeforePublish = delegate { };
    /// AW-50: progress for the launcher's window ("recovering", "checking", "downloading", "installing").
    internal static Action<string> PhaseChanged = delegate { };
    internal static Action<long, long> BytesReceived = delegate { };
    private static readonly JavaScriptSerializer Json = new JavaScriptSerializer { MaxJsonLength = 16777216 };

    internal static string Sha(byte[] bytes)
    {
        using (var hash = SHA256.Create())
            return BitConverter.ToString(hash.ComputeHash(bytes)).Replace("-", "").ToLowerInvariant();
    }

    /// EV 1 (CM 12-04 14:00): the launcher is compiled without a target .NET version, so .NET Framework treats it as an
    /// old app and may offer only TLS 1.0 · 1.1 — GitHub refuses those. TLS 1.2 is added to whatever the PC allows.
    /// risks 105: a proxy that asks for the Windows sign-in gets the user's default credentials (system proxy only).
    internal static HttpWebRequest NewRequest(Uri uri)
    {
        ServicePointManager.SecurityProtocol |= SecurityProtocolType.Tls12;
        var request = (HttpWebRequest)WebRequest.Create(uri);
        IWebProxy proxy = WebRequest.GetSystemWebProxy();
        proxy.Credentials = CredentialCache.DefaultCredentials;
        request.Proxy = proxy;
        request.Timeout = 15000;
        request.ReadWriteTimeout = 15000;
        request.UserAgent = "BA-Planner-v7-Launcher/" + LauncherVersion;
        return request;
    }

    private static byte[] Download(string address)
    {
        var request = NewRequest(SecureUri(address));
        using (var response = (HttpWebResponse)request.GetResponse())
        {
            SecureUri(response.ResponseUri.AbsoluteUri);
            if (response.ContentLength > 1073741824) throw new InvalidDataException("update too large");
            using (var input = response.GetResponseStream())
            using (var output = new MemoryStream())
            {
                var buffer = new byte[65536];
                int count;
                while ((count = input.Read(buffer, 0, buffer.Length)) > 0)
                {
                    if (output.Length + count > 1073741824) throw new InvalidDataException("update too large");
                    output.Write(buffer, 0, count);
                    BytesReceived(output.Length, response.ContentLength);
                }
                return output.ToArray();
            }
        }
    }

    private static Uri SecureUri(string text)
    {
        Uri uri;
        if (!Uri.TryCreate(text, UriKind.Absolute, out uri) || uri.Scheme != "https" ||
            !String.IsNullOrEmpty(uri.UserInfo) || !String.IsNullOrEmpty(uri.Fragment))
            throw new InvalidDataException("HTTPS update URL required");
        return uri;
    }

    private static Dictionary<string, object> Object(object value)
    {
        var result = value as Dictionary<string, object>;
        if (result == null) throw new InvalidDataException("object required");
        return result;
    }

    private static Dictionary<string, object> ReadJson(byte[] raw)
    {
        if (raw.Length > 16777216) throw new InvalidDataException("JSON too large");
        return Object(Json.DeserializeObject(new UTF8Encoding(false, true).GetString(raw)));
    }

    private static void Keys(Dictionary<string, object> value, string[] required, string[] optional)
    {
        if (required.Any(key => !value.ContainsKey(key)) ||
            value.Keys.Any(key => !required.Contains(key) && !optional.Contains(key)))
            throw new InvalidDataException("unexpected fields");
    }

    private static void RequiredKeys(Dictionary<string, object> value, string[] required)
    {
        if (required.Any(key => !value.ContainsKey(key))) throw new InvalidDataException("missing fields");
    }

    private static string Text(Dictionary<string, object> value, string key)
    {
        object result;
        if (!value.TryGetValue(key, out result) || !(result is string)) throw new InvalidDataException("string required");
        return (string)result;
    }

    private static long Integer(object value)
    {
        if (!(value is int) && !(value is long)) throw new InvalidDataException("integer required");
        long result = Convert.ToInt64(value);
        if (result < 0) throw new InvalidDataException("nonnegative integer required");
        return result;
    }

    private static void Hex(string value)
    {
        if (!Regex.IsMatch(value, "^[a-f0-9]{64}$")) throw new InvalidDataException("SHA256 required");
    }

    private static void VersionSyntax(string value)
    {
        if (!Regex.IsMatch(value, @"^[0-9]+\.[0-9]+\.[0-9]+(?:-[0-9A-Za-z.-]+)?$"))
            throw new InvalidDataException("version required");
    }

    private static int NumberCompare(string a, string b)
    {
        a = a.TrimStart('0'); b = b.TrimStart('0');
        return a.Length != b.Length ? a.Length.CompareTo(b.Length) : String.CompareOrdinal(a, b);
    }

    internal static int CompareVersions(string a, string b)
    {
        VersionSyntax(a); VersionSyntax(b);
        var left = a.Split(new[] {'-'}, 2); var right = b.Split(new[] {'-'}, 2);
        var l = left[0].Split('.'); var r = right[0].Split('.');
        for (int i = 0; i < 3; i++) { int cmp = NumberCompare(l[i], r[i]); if (cmp != 0) return cmp; }
        if (left.Length == 1 || right.Length == 1) return right.Length.CompareTo(left.Length);
        l = left[1].Split('.'); r = right[1].Split('.');
        for (int i = 0; i < Math.Min(l.Length, r.Length); i++)
        {
            bool ln = Regex.IsMatch(l[i], "^[0-9]+$"); bool rn = Regex.IsMatch(r[i], "^[0-9]+$");
            int cmp = ln && rn ? NumberCompare(l[i], r[i]) : ln != rn ? (ln ? -1 : 1) : String.CompareOrdinal(l[i], r[i]);
            if (cmp != 0) return cmp;
        }
        return l.Length.CompareTo(r.Length);
    }

    internal static Dictionary<string, object> Descriptor(byte[] raw, string kind)
    {
        if (kind != "app" && kind != "data") throw new InvalidDataException("unknown update kind");
        var value = ReadJson(raw);
        // R9 (EV 12-08 03:48 · ㉕-c): a release for a newer launcher is told apart first — before any check a later
        // release may change (keys, schema, formats) — so the result says a new launcher is needed (launcher_too_old).
        // A malformed minLauncher is still refused below as a failed verification.
        string minimum = value.ContainsKey("minLauncher") ? value["minLauncher"] as string : null;
        bool tooOld;
        try { tooOld = minimum != null && CompareVersions(minimum, LauncherVersion) > 0; }
        catch (InvalidDataException) { tooOld = false; }
        if (tooOld) throw new LauncherTooOld();
        // R10 (㉕-c): the launcher is never replaced by an update (R-20 ②), so what it reads from a release stays
        // forward compatible — required keys stay strict, keys a later release adds are ignored (this descriptor, the
        // ZIP's release manifest and its pins, the data snapshot and its pins). The launcher's own markers stay exact.
        RequiredKeys(value, new[] {"schemaVersion","releaseType","appVersion","dataVersionId","dataSnapshotSha256","zipUrl","sha256","notes","minLauncher"});
        if (Integer(value["schemaVersion"]) != 1 || Text(value,"releaseType") != kind) throw new InvalidDataException("descriptor version/type");
        VersionSyntax(Text(value,"appVersion")); VersionSyntax(Text(value,"minLauncher"));
        if (!Regex.IsMatch(Text(value,"dataVersionId"), "^(jp|steam)-[a-z0-9][a-z0-9._-]*$")) throw new InvalidDataException("data version");
        Hex(Text(value,"sha256")); Hex(Text(value,"dataSnapshotSha256")); SecureUri(Text(value,"zipUrl"));
        if (Text(value,"notes").Length < 1 || Text(value,"notes").Length > 8192) throw new InvalidDataException("notes length");
        return value;
    }

    internal static string Portable(string name)
    {
        if (String.IsNullOrEmpty(name) || name.StartsWith("/") || name.IndexOfAny(new[] {'\\',':','\0'}) >= 0 || name.Any(Char.IsControl))
            throw new InvalidDataException("unsafe archive name");
        foreach (string part in name.Split('/'))
        {
            string stem = part.Split('.')[0];
            if (part.Length == 0 || part == "." || part == ".." || part.EndsWith(".") || part.EndsWith(" ") ||
                part.IndexOfAny(new[] {'<','>','"','|','?','*'}) >= 0 ||
                Regex.IsMatch(stem, "^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])$", RegexOptions.IgnoreCase))
                throw new InvalidDataException("unsafe archive component");
        }
        return name;
    }

    private static string Inside(string root, string relative)
    {
        Portable(relative);
        string prefix = Path.GetFullPath(root).TrimEnd(Path.DirectorySeparatorChar) + Path.DirectorySeparatorChar;
        string target = Path.GetFullPath(Path.Combine(root, relative.Replace('/', Path.DirectorySeparatorChar)));
        if (!target.StartsWith(prefix, StringComparison.OrdinalIgnoreCase)) throw new InvalidDataException("path escape");
        return target;
    }

    private static bool DataMember(string name)
    {
        return name.StartsWith("app/backend/data/", StringComparison.Ordinal) ||
            name == "app/.ba_planner_data_snapshot.json" || name == "app/CHANGELOG-data.md";
    }

    private static void NoLinks(string root)
    {
        if ((File.GetAttributes(root) & FileAttributes.ReparsePoint) != 0) throw new InvalidDataException("linked directory");
        foreach (string file in Directory.GetFileSystemEntries(root))
        {
            if ((File.GetAttributes(file) & FileAttributes.ReparsePoint) != 0) throw new InvalidDataException("linked member");
            if (Directory.Exists(file)) NoLinks(file);
        }
    }

    private static void CopyTree(string source, string target)
    {
        NoLinks(source);
        Directory.CreateDirectory(target);
        foreach (string file in Directory.GetFiles(source)) File.Copy(file, Path.Combine(target, Path.GetFileName(file)));
        foreach (string directory in Directory.GetDirectories(source)) CopyTree(directory, Path.Combine(target, Path.GetFileName(directory)));
    }

    /// AW-01 test hook (harness only): runs right after app-staging is created.
    internal static Action AfterStagingStarted = delegate { };

    // AW-01 (⑬): the exact bytes of the two recovery markers. Both are written through WriteMarker.
    internal const string StagingMarkerText = "{\"schemaVersion\":1,\"owner\":\"ba-planner-updater\",\"state\":\"staging\"}";
    internal const string JournalText = "{\"schemaVersion\":1,\"owner\":\"ba-planner-updater\"}";
    /// AW-01 (⑬) test hook (harness only): runs once a marker's temporary file is on disk, before the final name.
    internal static Action<string> BeforeMarkerRename = delegate { };
    private static readonly Regex MarkerTemporary = new Regex(@"^\.update-(staging|transaction)\.json\.[0-9a-f]{32}\.tmp$");

    /// AW-01 (⑬): a marker is written to a temporary file beside it, flushed through to the disk, then given its
    /// final name (File.Replace over an old one, else File.Move — both a rename on the same volume). A power cut
    /// leaves either no marker (and perhaps a temporary file the next run removes) or a complete one, never a part.
    private static void WriteMarker(string path, string text)
    {
        string temporary = path + "." + Guid.NewGuid().ToString("N") + ".tmp";
        try
        {
            byte[] bytes = new UTF8Encoding(false).GetBytes(text);
            using (var stream = new FileStream(temporary, FileMode.CreateNew, FileAccess.Write, FileShare.None, 4096, FileOptions.WriteThrough))
            {
                stream.Write(bytes, 0, bytes.Length);
                stream.Flush(true);
            }
            BeforeMarkerRename(path);
            if (File.Exists(path)) File.Replace(temporary, path, null);
            else File.Move(temporary, path);
        }
        finally
        {
            try { if (File.Exists(temporary)) File.Delete(temporary); }
            catch (IOException) { }
            catch (UnauthorizedAccessException) { }
        }
    }

    private enum MarkerKind { Valid, Damaged }

    /// AW-01 (⑬) rule for reading a marker. One that parses is judged by its fields as before. One that does not
    /// parse is ours but damaged only when its bytes — after trailing NUL bytes (space a power cut allocated but never
    /// filled) are dropped — are the start of, or all of, the exact text this updater writes; that covers a marker an
    /// older non-atomic writer left half written. Anything else is foreign and fails closed (nothing is removed).
    private static MarkerKind ReadMarker(string path, string canonical, Action<Dictionary<string, object>> check, string invalid)
    {
        byte[] expected = Encoding.UTF8.GetBytes(canonical);
        if (new FileInfo(path).Length > 65536) throw new InvalidDataException(invalid);
        byte[] raw = File.ReadAllBytes(path);
        try { check(ReadJson(raw)); return MarkerKind.Valid; }
        catch (Exception) { }
        int length = raw.Length;
        while (length > 0 && raw[length - 1] == 0) length--;
        if (length > expected.Length) throw new InvalidDataException(invalid);
        for (int i = 0; i < length; i++) if (raw[i] != expected[i]) throw new InvalidDataException(invalid);
        return MarkerKind.Damaged;
    }

    private static void CheckJournal(Dictionary<string, object> marker)
    {
        Keys(marker, new[] {"schemaVersion","owner"}, new string[0]);
        if (Integer(marker["schemaVersion"]) != 1 || Text(marker,"owner") != "ba-planner-updater")
            throw new InvalidDataException("invalid transaction");
    }

    private static void CheckStagingMarker(Dictionary<string, object> owned)
    {
        Keys(owned, new[] {"schemaVersion","owner","state"}, new string[0]);
        if (Integer(owned["schemaVersion"]) != 1 || Text(owned,"owner") != "ba-planner-updater" || Text(owned,"state") != "staging")
            throw new InvalidDataException("invalid staging marker");
    }

    private static List<string> MarkerTemporaries(string root)
    {
        var found = new List<string>();
        foreach (string file in Directory.GetFiles(root, ".update-*.tmp"))
            if (MarkerTemporary.IsMatch(Path.GetFileName(file))) found.Add(file);
        return found;
    }

    private static bool RecoveryPending(string root)
    {
        return File.Exists(Inside(root, ".update-transaction.json")) || File.Exists(Inside(root, ".update-staging.json")) ||
            MarkerTemporaries(root).Count > 0;
    }

    private static void DeleteStagingMarker(string root)
    {
        string marker = Inside(root, ".update-staging.json");
        if (File.Exists(marker)) File.Delete(marker);
    }

    /// AW-01: no journal means nothing was published, so app is the old install. A staging that carries our marker is
    /// an interrupted, never-published update: verify app, then remove it. Without the marker nothing is touched.
    /// (⑬) A damaged marker of ours counts as ours: it is written before app-staging exists, and Install refuses to
    /// start when app-staging is already there, so any app-staging beside it is the updater's.
    private static void RecoverUnpublishedStaging(string root)
    {
        string marker = Inside(root, ".update-staging.json");
        if (!File.Exists(marker)) return;
        ReadMarker(marker, StagingMarkerText, CheckStagingMarker, "invalid staging marker");
        if (Directory.Exists(Inside(root, "app-previous"))) throw new InvalidDataException("previous app without journal");
        var state = Installed(root);
        ValidateSnapshot(Inside(root, "app"), Text(state, "dataSnapshotSha256"));
        DeleteOwnedTree(root, "app-staging");
        File.Delete(marker);
    }

    private static void DeleteOwnedTree(string root, string name)
    {
        if (name != "app-staging" && name != "app-previous") throw new InvalidDataException("not updater-owned");
        string path = Inside(root, name);
        if (!Directory.Exists(path)) return;
        NoLinks(path);
        Directory.Delete(path, true);
    }

    private static void ValidateSnapshot(string app, string expected)
    {
        var raw = File.ReadAllBytes(Path.Combine(app,".ba_planner_data_snapshot.json"));
        if (Sha(raw) != expected) throw new InvalidDataException("snapshot SHA mismatch");
        var snapshot = ReadJson(raw);
        if (Integer(snapshot["schemaVersion"]) != 1) throw new InvalidDataException("snapshot version");
        RequiredKeys(snapshot,new[] {"schemaVersion","dataVersionId","lockSha256","pins","extracts","provenanceScope","files"}); // R10: unknown keys ignored
        Hex(Text(snapshot,"lockSha256"));
        if (!Regex.IsMatch(Text(snapshot,"dataVersionId"),"^(jp|steam)-[a-z0-9][a-z0-9._-]*$") ||
            Text(snapshot,"provenanceScope")!="lock-records-only; shipped-files-hashed-separately; manual-fields-retained")
            throw new InvalidDataException("snapshot identity/provenance");
        var files = snapshot["files"] as object[];
        if (files==null || files.Length==0) throw new InvalidDataException("snapshot files");
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        foreach (object rawPin in files)
        {
            var pin=Object(rawPin); RequiredKeys(pin,new[] {"path","bytes","sha256"}); // R10
            string relative = Portable(Text(pin,"path"));
            if (!relative.StartsWith("backend/data/", StringComparison.Ordinal) || !seen.Add(relative)) throw new InvalidDataException("snapshot scope");
            Hex(Text(pin,"sha256"));
            byte[] bytes = File.ReadAllBytes(Inside(app,relative));
            if (bytes.LongLength != Integer(pin["bytes"]) || Sha(bytes) != Text(pin,"sha256")) throw new InvalidDataException("snapshot file differs");
        }
        string data = Path.Combine(app,"backend","data");
        if (!Directory.Exists(data)) throw new InvalidDataException("data missing");
        NoLinks(data);
        foreach (string file in Directory.GetFiles(data,"*",SearchOption.AllDirectories))
        {
            string relative = file.Substring(app.TrimEnd(Path.DirectorySeparatorChar).Length + 1).Replace('\\','/');
            if (!seen.Contains(relative)) throw new InvalidDataException("unlisted data file");
        }
    }

    /// AW-26: an app folder is kept (or restored) only when it can start: its data matches its snapshot and the app
    /// executable is there — the same two things Install requires of app-staging before it publishes.
    private static void ValidateApp(string app, string expected)
    {
        ValidateSnapshot(app, expected);
        if (!File.Exists(Path.Combine(app, "ba_planner_v7.exe"))) throw new InvalidDataException("app executable missing");
    }

    /// AW-18: after a failed recovery the launcher opens app/ only when it passes ValidateApp.
    internal static bool AppLaunchable(string root)
    {
        try
        {
            root = Path.GetFullPath(root);
            var state = Installed(root);
            ValidateApp(Inside(root, "app"), Text(state, "dataSnapshotSha256"));
            return true;
        }
        catch (Exception) { return false; }
    }

    /// AW-18 (⑭): a launch that leaves the update alone (an unknown same-named process is running and the user chose
    /// to open anyway) still must not open an app a failed recovery could not verify. Every failed recovery leaves its
    /// journal, staging marker or marker temporaries behind, so while any of them is there app/ must pass ValidateApp;
    /// without them nothing was interrupted and the launch is the ordinary one.
    internal static bool LaunchableWithoutUpdate(string root)
    {
        try
        {
            root = Path.GetFullPath(root);
            return !RecoveryPending(root) || AppLaunchable(root);
        }
        catch (Exception) { return false; }
    }

    internal static void Install(string root, Dictionary<string, object> descriptor, byte[] zipBytes)
    {
        descriptor=Descriptor(Encoding.UTF8.GetBytes(Json.Serialize(descriptor)),Text(descriptor,"releaseType"));
        root = Path.GetFullPath(root);
        string app = Inside(root,"app"), staging = Inside(root,"app-staging"), previous = Inside(root,"app-previous");
        if (Directory.Exists(staging) || Directory.Exists(previous)) throw new InvalidDataException("unfinished update needs recovery");
        NoLinks(root);
        if (Sha(zipBytes) != Text(descriptor,"sha256")) throw new InvalidDataException("ZIP SHA mismatch");
        string kind = Text(descriptor,"releaseType");
        var installed=Installed(root);
        if (kind=="data" && Text(descriptor,"appVersion")!=Text(installed,"appVersion") ||
            kind=="app" && CompareVersions(Text(descriptor,"appVersion"),Text(installed,"appVersion"))<0)
            throw new InvalidDataException("incompatible app version or downgrade");
        bool moved = false;
        try
        {
            using (var memory = new MemoryStream(zipBytes, false))
            using (var zip = new ZipArchive(memory,ZipArchiveMode.Read))
            {
                var members = new Dictionary<string,ZipArchiveEntry>(StringComparer.OrdinalIgnoreCase);
                long totalBytes=0;
                foreach (var entry in zip.Entries)
                {
                    if (entry.Length>1073741824 || totalBytes>4294967296L-entry.Length) throw new InvalidDataException("archive expansion limit");
                    totalBytes+=entry.Length;
                    string name = Portable(entry.FullName);
                    int mode = (entry.ExternalAttributes >> 16) & 0xF000;
                    if (mode == 0xA000 || mode == 0x4000 || !members.TryAddCompat(name,entry)) throw new InvalidDataException("linked/directory/duplicate ZIP member");
                }
                ZipArchiveEntry manifestEntry;
                if (!members.TryGetValue("release-manifest.json",out manifestEntry)) throw new InvalidDataException("manifest missing");
                var manifest = ReadJson(ReadEntry(manifestEntry,16777216));
                // R10: unknown keys ignored; the two optional policy keys are still checked below when present.
                RequiredKeys(manifest,new[] {"schemaVersion","releaseType","appVersion","dataVersionId","dataSnapshotSha256","files"});
                if (Integer(manifest["schemaVersion"]) != 1) throw new InvalidDataException("manifest version");
                foreach (string key in new[] {"releaseType","appVersion","dataVersionId","dataSnapshotSha256"})
                    if (Text(manifest,key) != Text(descriptor,key)) throw new InvalidDataException("manifest descriptor mismatch");
                if (manifest.ContainsKey("bundledUiAssets") && (!(manifest["bundledUiAssets"] is bool) || kind == "data" && (bool)manifest["bundledUiAssets"]))
                    throw new InvalidDataException("UI policy");
                if (manifest.ContainsKey("bundledRecognitionAssets") && (!(manifest["bundledRecognitionAssets"] is bool) || kind == "data" && (bool)manifest["bundledRecognitionAssets"]))
                    throw new InvalidDataException("recognition policy");
                var listed = new Dictionary<string,Dictionary<string,object>>(StringComparer.OrdinalIgnoreCase);
                var files = manifest["files"] as object[];
                if (files == null || files.Length == 0) throw new InvalidDataException("file list missing");
                foreach (object raw in files)
                {
                    var pin = Object(raw); RequiredKeys(pin,new[] {"path","bytes","sha256"}); // R10
                    string name = Portable(Text(pin,"path")); Hex(Text(pin,"sha256")); Integer(pin["bytes"]);
                    if (name == "release-manifest.json" || !listed.TryAddCompat(name,pin) || !members.ContainsKey(name) ||
                        kind == "data" && !DataMember(name) || kind == "app" && name != "BA Planner v7.exe" && !name.StartsWith("app/",StringComparison.Ordinal))
                        throw new InvalidDataException("package membership/scope");
                }
                if (listed.Count + 1 != members.Count) throw new InvalidDataException("unlisted ZIP member");
                // AW-01: mark the staging as ours before it exists. A power cut from here until the journal below leaves
                // app untouched and app-staging unpublished; the next run removes that marked staging (TryUpdate).
                WriteMarker(Inside(root,".update-staging.json"),StagingMarkerText);
                if (kind == "data") CopyTree(app,staging); else Directory.CreateDirectory(staging);
                AfterStagingStarted();
                foreach (var pair in listed)
                {
                    var entry = members[pair.Key];
                    byte[] bytes = ReadEntry(entry,1073741824);
                    if (bytes.LongLength != Integer(pair.Value["bytes"]) || Sha(bytes) != Text(pair.Value,"sha256")) throw new InvalidDataException("member SHA mismatch");
                    if (pair.Key == "BA Planner v7.exe") continue; // No running launcher replacement.
                    string target = Inside(staging,pair.Key.Substring(4));
                    Directory.CreateDirectory(Path.GetDirectoryName(target)); File.WriteAllBytes(target,bytes);
                }
                if (kind == "data")
                {
                    var incoming = ReadJson(File.ReadAllBytes(Path.Combine(staging,".ba_planner_data_snapshot.json")));
                    var allowed = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
                    var incomingFiles=incoming["files"] as object[];
                    if (incomingFiles==null) throw new InvalidDataException("snapshot inventory");
                    foreach (object rawPin in incomingFiles) allowed.Add(Portable(Text(Object(rawPin),"path")));
                    foreach (string file in Directory.GetFiles(Path.Combine(staging,"backend","data"),"*",SearchOption.AllDirectories))
                    {
                        string relative = file.Substring(staging.Length+1).Replace('\\','/');
                        if (!allowed.Contains(relative)) File.Delete(file); // Only staging/backend/data.
                    }
                }
                ValidateSnapshot(staging,Text(descriptor,"dataSnapshotSha256"));
                if (Text(ReadJson(File.ReadAllBytes(Path.Combine(staging,".ba_planner_data_snapshot.json"))),"dataVersionId")!=Text(descriptor,"dataVersionId"))
                    throw new InvalidDataException("snapshot data version differs");
                if (!File.Exists(Path.Combine(staging,"ba_planner_v7.exe"))) throw new InvalidDataException("app executable missing");
                File.WriteAllText(Path.Combine(staging,".ba_planner_install.json"),Json.Serialize(new Dictionary<string,object> {
                    {"appVersion",Text(descriptor,"appVersion")},{"dataVersionId",Text(descriptor,"dataVersionId")},
                    {"dataSnapshotSha256",Text(descriptor,"dataSnapshotSha256")}}),new UTF8Encoding(false));
            }
            WriteMarker(Inside(root,".update-transaction.json"),JournalText);
            if (Directory.Exists(app)) { MoveDirectory(app,previous); moved = true; }
            BeforePublish();
            MoveDirectory(staging,app);
            try { DeleteOwnedTree(root,"app-previous"); File.Delete(Inside(root,".update-transaction.json")); }
            catch (IOException) { } catch (UnauthorizedAccessException) { }
        }
        catch
        {
            if (moved && !Directory.Exists(app) && Directory.Exists(previous))
            {
                string restoredVersion;
                try
                {
                    MoveDirectory(previous,app);
                    var restored=Installed(root);
                    ValidateApp(app,Text(restored,"dataSnapshotSha256"));
                    restoredVersion=Text(restored,"appVersion");
                }
                catch (Exception error) { throw new RecoveryFailure(error); }
                throw new RestoredAfterPublishFailure(restoredVersion);
            }
            throw;
        }
        finally
        {
            if (Directory.Exists(staging)) DeleteOwnedTree(root,"app-staging");
            if (!Directory.Exists(staging)) DeleteStagingMarker(root);
        }
    }

    private static byte[] ReadEntry(ZipArchiveEntry entry, long maximum)
    {
        if (entry.Length > maximum) throw new InvalidDataException("archive member too large");
        using (var source = entry.Open())
        using (var output = new MemoryStream())
        {
            byte[] buffer = new byte[65536]; int read;
            while ((read=source.Read(buffer,0,buffer.Length)) > 0)
            {
                if (output.Length+read > maximum) throw new InvalidDataException("archive expansion limit");
                output.Write(buffer,0,read);
            }
            return output.ToArray();
        }
    }

    private sealed class RestoredAfterPublishFailure : IOException
    {
        internal readonly string AppVersion;
        internal RestoredAfterPublishFailure(string appVersion) { AppVersion=appVersion; }
    }

    private sealed class RecoveryFailure : IOException
    {
        internal RecoveryFailure(Exception inner) : base("previous installation could not be verified",inner) { }
    }

    /// R9 (㉕-c): the release's minLauncher is above this launcher's version; recorded as launcher_too_old.
    private sealed class LauncherTooOld : Exception
    {
        internal LauncherTooOld() : base("launcher too old") { }
    }

    [ThreadStatic] private static bool recordMayCreate;
    /// AW-19: false while this launch makes no check (no channel, or automatic checks off without a manual check).
    /// A failure is then not written, so the last result stays as the contract says; a verified rollback still is.
    [ThreadStatic] private static bool recordFailures;

    /// AW-30: the user root is set up when the backend left its migration marker or an account catalog there.
    internal static bool UserRootReady(string userRoot)
    {
        return File.Exists(Path.Combine(userRoot, ".v7-migration.json")) ||
            File.Exists(Path.Combine(userRoot, "repository", "catalog.json"));
    }

    private static bool Record(string directory, string outcome, string reason, string version=null)
    {
        bool changed = outcome=="updated_app" || outcome=="updated_data";
        if (outcome=="failed" && !recordFailures) return changed;
        string parent;
        try { parent = Path.GetDirectoryName(Path.GetFullPath(directory)); }
        catch (Exception) { return changed; }
        if (!recordMayCreate && !Directory.Exists(directory) && (parent == null || !UserRootReady(parent))) return changed;
        string temporary=null;
        try
        {
            Directory.CreateDirectory(directory);
            string destination=Path.Combine(directory,"last-result.json");
            temporary=Path.Combine(directory,"last-result-"+Guid.NewGuid().ToString("N")+".tmp");
            var record=new Dictionary<string,object> {
                {"schemaVersion",1},{"checkedAtUtc",DateTime.UtcNow.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'",System.Globalization.CultureInfo.InvariantCulture)},
                {"outcome",outcome},{"reason",reason}
            };
            if (version!=null) record.Add("version",version);
            File.WriteAllText(temporary,Json.Serialize(record),new UTF8Encoding(false));
            if (File.Exists(destination)) File.Replace(temporary,destination,null);
            else File.Move(temporary,destination);
        }
        catch (IOException) { }
        catch (UnauthorizedAccessException) { }
        finally
        {
            try { if (temporary!=null) File.Delete(temporary); }
            catch (IOException) { }
            catch (UnauthorizedAccessException) { }
        }
        return changed;
    }

    internal static bool TryUpdate(string root, string preferencesRoot)
    {
        return TryUpdate(root, preferencesRoot, true);
    }

    internal static bool TryUpdate(string root, string preferencesRoot, bool mayCreateUserRoot)
    {
        bool launchable;
        return TryUpdate(root, preferencesRoot, mayCreateUserRoot, out launchable);
    }

    private static string ChannelFile(string root)
    {
        string config=Inside(root,"update-channel.json");
        if (!File.Exists(config)) config=Inside(root,"app/update-channel.json");
        return File.Exists(config) ? config : null;
    }

    /// R6 (EV 12-07 21:24 · ㉕-c): the portrait pack to fetch. The app's own channel file (app\update-channel.json,
    /// replaced by every app update) is read first, then the install-root one; the first holding a "portraitPack"
    /// object decides. No such entry (or no install root) = the built-in pack. A malformed entry throws (the launcher
    /// records reason "channel" and fetches nothing). Keys a later release adds inside the entry are ignored (R-20 ②).
    internal static PortraitFeed PortraitFeedOf(string root)
    {
        if (root == null) return PortraitPack.BuiltIn();
        root = Path.GetFullPath(root);
        foreach (string relative in new[] {"app/update-channel.json","update-channel.json"})
        {
            string path = Inside(root, relative);
            if (!File.Exists(path)) continue;
            object value;
            if (!ReadJson(File.ReadAllBytes(path)).TryGetValue(PortraitPack.ChannelKey, out value) || value == null) continue;
            var entry = Object(value);
            RequiredKeys(entry, new[] {"url","bytes","sha256","file"});
            string url = Text(entry, "url");
            SecureUri(url);
            long bytes = Integer(entry["bytes"]);
            if (bytes < 1 || bytes > PortraitPack.MaxBytes) throw new InvalidDataException("portrait pack size");
            string sha = Text(entry, "sha256");
            Hex(sha);
            string name = Text(entry, "file");
            if (name.Length > 64 || !Regex.IsMatch(name, @"^[a-z0-9][a-z0-9_-]*(?:\.[a-z0-9_-]+)*\.zip\z"))
                throw new InvalidDataException("portrait pack name");
            return new PortraitFeed { Url = url, Bytes = bytes, Sha256 = sha, FileName = name };
        }
        return PortraitPack.BuiltIn();
    }

    private static bool CheckWanted(string root, string preferencesRoot)
    {
        return ChannelFile(root)!=null && (!File.Exists(Path.Combine(preferencesRoot,"auto_update_disabled.flag")) ||
            File.Exists(Path.Combine(preferencesRoot,"check_now.flag")));
    }

    internal static readonly TimeSpan FailureQuietPeriod = TimeSpan.FromHours(24);

    /// EV 8: true when the last result is a failure written less than [FailureQuietPeriod] ago. A missing, unreadable or
    /// future-dated result is not a recent failure (the check runs).
    private static bool RecentFailure(string preferencesRoot)
    {
        try
        {
            var file=new FileInfo(Path.Combine(preferencesRoot,"last-result.json"));
            if (!file.Exists || file.Length>65536) return false;
            var record=Json.DeserializeObject(File.ReadAllText(file.FullName,Encoding.UTF8)) as Dictionary<string,object>;
            object outcome, checkedAt;
            if (record==null || !record.TryGetValue("outcome",out outcome) || !"failed".Equals(outcome) ||
                !record.TryGetValue("checkedAtUtc",out checkedAt) || !(checkedAt is string)) return false;
            DateTime written;
            if (!DateTime.TryParseExact((string)checkedAt,"yyyy-MM-dd'T'HH:mm:ss'Z'",CultureInfo.InvariantCulture,
                    DateTimeStyles.AssumeUniversal|DateTimeStyles.AdjustToUniversal,out written)) return false;
            TimeSpan age=DateTime.UtcNow-written;
            return age>=TimeSpan.Zero && age<FailureQuietPeriod;
        }
        catch (Exception) { return false; }
    }

    /// EV 8: an update writes app-staging, its markers and app-previous beside app/; a file this user cannot create
    /// there means the install would fail after the whole download. The probe deletes itself when closed.
    private static void WritableCheck(string root)
    {
        string probe=Inside(root,".write-check-"+Guid.NewGuid().ToString("N")+".tmp");
        using (new FileStream(probe,FileMode.CreateNew,FileAccess.Write,FileShare.None,1,FileOptions.DeleteOnClose)) { }
    }

    /// AW-30: [mayCreateUserRoot] false (default user folder) means the result folder is created only inside a user
    /// root the backend already set up — otherwise a first check on a new PC leaves v7/update/ behind and the backend
    /// refuses that folder (v7_destination_unrecognised). The check itself runs either way.
    /// AW-18: [launchable] is false only when finishing an interrupted update failed and app/ then fails ValidateApp;
    /// the launcher must not open that app.
    internal static bool TryUpdate(string root, string preferencesRoot, bool mayCreateUserRoot, out bool launchable)
    {
        recordMayCreate = mayCreateUserRoot;
        recordFailures = true;
        launchable = true;
        string failure="recovery_failed";
        try
        {
            root = Path.GetFullPath(root);
            // AW-19: whether this launch checks is decided before the install folder is scanned. Without a channel or
            // with automatic checks off (and no manual check) only an interrupted update is finished.
            recordFailures = CheckWanted(root, preferencesRoot);
            if (!recordFailures && !RecoveryPending(root)) return false;
            NoLinks(root);
            string app=Inside(root,"app"), previous=Inside(root,"app-previous"), journal=Inside(root,".update-transaction.json");
            if (File.Exists(journal))
            {
                PhaseChanged("recovering");
                bool damaged=ReadMarker(journal,JournalText,CheckJournal,"invalid transaction")==MarkerKind.Damaged;
                if (damaged && Directory.Exists(app))
                {
                    // AW-01 (⑬): the journal is complete before anything moves, so a damaged one beside app means the
                    // publish never started: keep app (verified), drop the journal, finish like an unpublished staging.
                    // With app-previous also there the order is unknown: keep both and stop (fail closed).
                    if (Directory.Exists(previous)) throw new InvalidDataException("damaged transaction beside a moved app");
                    var current=Installed(root);
                    ValidateApp(app,Text(current,"dataSnapshotSha256"));
                    File.Delete(journal);
                    RecoverUnpublishedStaging(root);
                }
                else
                {
                    // A valid journal, or a damaged one with app missing: putting a verified app-previous back is safe.
                    string rollbackReason=null;
                    if (!Directory.Exists(app))
                    {
                        var old=Installed(root,"app-previous");
                        ValidateApp(previous,Text(old,"dataSnapshotSha256"));
                        MoveDirectory(previous,app);
                        rollbackReason="install_failed";
                    }
                    if (Directory.Exists(app))
                    {
                        try
                        {
                            var state=Installed(root);
                            ValidateApp(app,Text(state,"dataSnapshotSha256"));
                        }
                        catch
                        {
                            if (!Directory.Exists(previous)) throw;
                            var old=Installed(root,"app-previous");
                            ValidateApp(previous,Text(old,"dataSnapshotSha256"));
                            string rejected=Inside(root,"app-rejected-"+Guid.NewGuid().ToString("N"));
                            MoveDirectory(app,rejected);
                            try { MoveDirectory(previous,app); }
                            catch { MoveDirectory(rejected,app); throw; }
                            rollbackReason="verification_failed";
                        }
                        DeleteOwnedTree(root,"app-staging"); DeleteOwnedTree(root,"app-previous"); File.Delete(journal);
                        DeleteStagingMarker(root);
                        DeleteMarkerTemporaries(root);
                        if (rollbackReason!=null)
                            return Record(preferencesRoot,"rolled_back",rollbackReason,Text(Installed(root),"appVersion"));
                    }
                }
            }
            else
            {
                if (File.Exists(Inside(root,".update-staging.json"))) PhaseChanged("recovering");
                RecoverUnpublishedStaging(root);
            }
            DeleteMarkerTemporaries(root);
            if (!CheckWanted(root, preferencesRoot)) return false;
            string now=Path.Combine(preferencesRoot,"check_now.flag");
            // EV 8 (CM 12-04 14:00): after a failed check the automatic one waits a day — a bad network or a broken
            // release must not cost every launch a long wait. A manual check (check_now) still runs. Nothing is
            // written, so the last result keeps the failure and its time.
            if (!File.Exists(now) && RecentFailure(preferencesRoot)) return false;
            recordFailures = true;
            failure="channel_invalid";
            if (File.Exists(now)) File.Delete(now);
            var channel=ReadJson(File.ReadAllBytes(ChannelFile(root)));
            // R-20 ②: the launcher is never replaced by an update, so the channel file must stay forward compatible.
            // Required keys stay strict; keys a later release adds (for example a JP pack feed in 1.1) are ignored here.
            RequiredKeys(channel,new[] {"latestAppUrl","latestDataUrl"});
            string appUrl=Text(channel,"latestAppUrl"), dataUrl=Text(channel,"latestDataUrl");
            SecureUri(appUrl); SecureUri(dataUrl);
            failure="verification_failed";
            var installed=Installed(root);
            PhaseChanged("checking");
            failure="download_failed";
            byte[] descriptorBytes=Fetch(appUrl);
            failure="verification_failed";
            var update=Descriptor(descriptorBytes,"app");
            int comparison=CompareVersions(Text(update,"appVersion"),Text(installed,"appVersion"));
            if (comparison<0) return Record(preferencesRoot,"up_to_date",null);
            if (comparison==0)
            {
                failure="download_failed";
                descriptorBytes=Fetch(dataUrl);
                failure="verification_failed";
                update=Descriptor(descriptorBytes,"data");
                if (Text(update,"appVersion")!=Text(installed,"appVersion") ||
                    Text(update,"dataSnapshotSha256")==Text(installed,"dataSnapshotSha256"))
                    return Record(preferencesRoot,"up_to_date",null);
            }
            // EV 8: an install folder this user cannot write (Program Files and the like) fails before the download,
            // not after it.
            failure="install_failed";
            WritableCheck(root);
            failure="download_failed";
            PhaseChanged("downloading");
            byte[] payload=Fetch(Text(update,"zipUrl"));
            failure="install_failed";
            PhaseChanged("installing");
            try { Install(root,update,payload); }
            catch (InvalidDataException) { failure="verification_failed"; throw; }
            bool appUpdate=comparison>0;
            return Record(preferencesRoot,appUpdate?"updated_app":"updated_data",null,Text(update,appUpdate?"appVersion":"dataVersionId"));
        }
        catch (RestoredAfterPublishFailure restored) { return Record(preferencesRoot,"rolled_back","install_failed",restored.AppVersion); }
        catch (RecoveryFailure) { launchable=AppLaunchable(root); return Record(preferencesRoot,"failed","recovery_failed"); }
        catch (LauncherTooOld) { return Record(preferencesRoot,"failed","launcher_too_old"); }
        catch
        {
            if (failure=="recovery_failed") launchable=AppLaunchable(root);
            return Record(preferencesRoot,"failed",failure);
        }
    }

    private static void DeleteMarkerTemporaries(string root)
    {
        foreach (string file in MarkerTemporaries(root))
        {
            try { if ((File.GetAttributes(file) & FileAttributes.ReparsePoint) == 0) File.Delete(file); }
            catch (IOException) { }
            catch (UnauthorizedAccessException) { }
        }
    }

    private static Dictionary<string,object> Installed(string root)
    {
        return Installed(root,"app");
    }

    private static Dictionary<string,object> Installed(string root,string directory)
    {
        if (directory!="app" && directory!="app-previous") throw new InvalidDataException("install directory");
        string state=Inside(root,directory+"/.ba_planner_install.json");
        var value=ReadJson(File.ReadAllBytes(File.Exists(state)?state:Inside(root,"release-manifest.json")));
        VersionSyntax(Text(value,"appVersion")); Hex(Text(value,"dataSnapshotSha256"));
        return value;
    }

    private static bool TryAddCompat<T>(this Dictionary<string,T> target,string key,T value)
    {
        if (target.ContainsKey(key)) return false;
        target.Add(key,value); return true;
    }

    // R-14: right after a folder is written, Windows can deny renaming it for a moment while
    // another process (a virus scanner or the indexer) still holds a handle inside it. Only
    // access-denied, sharing and lock violations retry, and only while the source is still there
    // and the target is still free. The uncontended path is the single Directory.Move as before.
    private const int MoveAttempts = 6; // waits 0.1 + 0.2 + 0.4 + 0.8 + 1.6 s at most

    private static void MoveDirectory(string source, string target)
    {
        for (int attempt = 1; ; attempt++)
        {
            try { Directory.Move(source,target); return; }
            catch (Exception error)
            {
                if (attempt >= MoveAttempts || !TransientMoveError(error) ||
                    !Directory.Exists(source) || Directory.Exists(target) || File.Exists(target)) throw;
            }
            System.Threading.Thread.Sleep(100 << (attempt - 1));
        }
    }

    private static bool TransientMoveError(Exception error)
    {
        if (error is UnauthorizedAccessException) return true;
        if (!(error is IOException) || error is FileNotFoundException || error is DirectoryNotFoundException ||
            error is PathTooLongException) return false;
        int code = error.HResult & 0xFFFF;
        return (error.HResult & unchecked((int)0xFFFF0000)) == unchecked((int)0x80070000) &&
            (code == 5 || code == 32 || code == 33); // ACCESS_DENIED, SHARING_VIOLATION, LOCK_VIOLATION
    }
}
