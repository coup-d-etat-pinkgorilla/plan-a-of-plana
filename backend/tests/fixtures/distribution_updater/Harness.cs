using System;
using System.Collections.Generic;
using System.IO;
using System.Net;
using System.Web.Script.Serialization;

internal static class UpdaterHarness
{
    private static int Main(string[] args)
    {
        try
        {
            var json=new JavaScriptSerializer();
            if (args[0]=="versions")
            {
                Console.WriteLine(DistributionUpdater.CompareVersions(args[1],args[2]));
            }
            else if (args[0]=="install" || args[0]=="installfail" || args[0]=="installcrash" ||
                     args[0]=="installcrashmarker" || args[0]=="installcrashjournal")
            {
                if (args[0]=="installfail") DistributionUpdater.BeforePublish=delegate { throw new IOException("synthetic publish failure"); };
                // AW-01: a power cut while staging is written — the process ends without running any finally block.
                if (args[0]=="installcrash") DistributionUpdater.AfterStagingStarted=delegate { Environment.Exit(3); };
                // AW-01 (⑬): a power cut right after a marker's temporary file is on disk, before it gets its name.
                string crashAt=args[0]=="installcrashmarker" ? ".update-staging.json" : args[0]=="installcrashjournal" ? ".update-transaction.json" : null;
                if (crashAt!=null) DistributionUpdater.BeforeMarkerRename=delegate(string path) {
                    if (Path.GetFileName(path)==crashAt) Environment.Exit(3);
                };
                var descriptor=DistributionUpdater.Descriptor(File.ReadAllBytes(args[2]),args[4]);
                DistributionUpdater.Install(args[1],descriptor,File.ReadAllBytes(args[3]));
                Console.WriteLine("installed");
            }
            else if (args[0]=="try" || args[0]=="tryfail" || args[0]=="trydefault")
            {
                if (args[0]=="tryfail") DistributionUpdater.BeforePublish=delegate { throw new IOException("synthetic publish failure"); };
                var map=(Dictionary<string,object>)json.DeserializeObject(File.ReadAllText(args[3]));
                var requested=new List<string>();
                var phases=new List<string>();
                DistributionUpdater.Fetch=delegate(string url) {
                    requested.Add(url);
                    if (!map.ContainsKey(url)) throw new IOException("synthetic offline");
                    return File.ReadAllBytes((string)map[url]);
                };
                // AW-50: the phases the launcher's progress window would show, in order.
                DistributionUpdater.PhaseChanged=delegate(string phase) { phases.Add(phase); };
                // AW-30: trydefault = the launcher's default user folder (it may not create an unset-up user root).
                bool launchable;
                bool changed=DistributionUpdater.TryUpdate(args[1],args[2],args[0]!="trydefault",out launchable);
                Console.WriteLine(json.Serialize(new Dictionary<string,object> {
                    {"changed",changed},{"requested",requested},{"launchable",launchable},{"phases",phases}}));
            }
            else if (args[0]=="portrait")
            {
                // CM 12-07 10:40: args[1] user root, args[2] preferences root, args[3] URL → file map (missing = offline).
                var map=(Dictionary<string,object>)json.DeserializeObject(File.ReadAllText(args[3]));
                var requested=new List<string>();
                var phases=new List<string>();
                DistributionUpdater.Fetch=delegate(string url) {
                    requested.Add(url);
                    if (!map.ContainsKey(url)) throw new IOException("synthetic offline");
                    // ㉕-c R2: "404" = the release asset is not published (the launcher reads it as reason "none").
                    if ("404".Equals(map[url])) throw new FileNotFoundException("synthetic 404");
                    return File.ReadAllBytes((string)map[url]);
                };
                DistributionUpdater.PhaseChanged=delegate(string phase) { phases.Add(phase); };
                // ㉕-c R6: args[4] (optional) = install root whose app channel file names the pack.
                string outcome=args.Length>4 ? PortraitPack.TryFetch(args[4],args[1],args[2])
                                             : PortraitPack.TryFetch(args[1],args[2]);
                Console.WriteLine(json.Serialize(new Dictionary<string,object> {
                    {"outcome",outcome},{"requested",requested},{"phases",phases}}));
            }
            else if (args[0]=="launcherinfo")
            {
                // ㉕-c R7: args[1] preferences root, args[2] "create" (a chosen user folder) or "default".
                LauncherInfo.Publish(args[1],args[2]=="create");
                Console.WriteLine(json.Serialize(new Dictionary<string,object> {
                    {"text",LauncherInfo.Text()},{"variable",LauncherInfo.EnvironmentVariable},
                    {"environment",Environment.GetEnvironmentVariable(LauncherInfo.EnvironmentVariable)}}));
            }
            else if (args[0]=="vcruntime")
            {
                // AW-22: args[1..] are the DLL names this fake PC has.
                Console.OutputEncoding=new System.Text.UTF8Encoding(false);
                var present=new HashSet<string>(StringComparer.OrdinalIgnoreCase);
                for (int i=1;i<args.Length;i++) present.Add(args[i]);
                var missing=VcRuntimeCheck.Missing(name => present.Contains(name));
                Console.WriteLine(json.Serialize(new Dictionary<string,object> {{"missing",missing},{"message",missing.Count==0?null:VcRuntimeCheck.Message(missing)}}));
            }
            else if (args[0]=="running")
            {
                // AW-49: args[1] is this install's app path; each later one is a same-named process: a path,
                // "denied" (its path read is refused) or "exited" (it ended while being read).
                Console.OutputEncoding=new System.Text.UTF8Encoding(false);
                var readers=new List<Func<string>>();
                for (int i=2;i<args.Length;i++)
                {
                    string token=args[i];
                    readers.Add(delegate {
                        if (token=="denied") throw new System.ComponentModel.Win32Exception(5);
                        if (token=="exited") throw new InvalidOperationException("synthetic exit");
                        return token;
                    });
                }
                Console.WriteLine(json.Serialize(new Dictionary<string,object> {
                    {"state",LauncherChecks.Classify(args[1],readers).ToString()},{"message",LauncherChecks.UnknownRunningMessage}}));
            }
            else if (args[0]=="userroot")
            {
                // AW-56: args = install root, effective user root, BA_PLANNER_USER_DIR, BA_PLANNER_STORAGE_ROOT ("-" = unset).
                Console.OutputEncoding=new System.Text.UTF8Encoding(false);
                Func<string,string> unset=delegate(string value) { return value=="-" ? null : value; };
                Console.WriteLine(json.Serialize(new Dictionary<string,object> {
                    {"problem",LauncherChecks.UserRootProblem(args[1],args[2],unset(args[3]),unset(args[4]))}}));
            }
            else if (args[0]=="skiplaunch")
            {
                // AW-18 (⑭): the launcher's check when an unknown same-named process makes it leave the update alone.
                Console.WriteLine(json.Serialize(new Dictionary<string,object> {
                    {"launchable",DistributionUpdater.LaunchableWithoutUpdate(args[1])}}));
            }
            else if (args[0]=="progresstext")
            {
                Console.OutputEncoding=new System.Text.UTF8Encoding(false);
                Console.WriteLine(json.Serialize(new Dictionary<string,object> {
                    {"text",LauncherChecks.ProgressText(args[1],long.Parse(args[2]),long.Parse(args[3]))},
                    {"blocked",LauncherChecks.RecoveryBlockedMessage}}));
            }
            else if (args[0]=="request")
            {
                // EV 1 · risks 105: the request the launcher sends (nothing is sent here).
                var request=DistributionUpdater.NewRequest(new Uri(args[1]));
                Console.WriteLine(json.Serialize(new Dictionary<string,object> {
                    {"tls12",(ServicePointManager.SecurityProtocol & SecurityProtocolType.Tls12)!=0},
                    {"proxyDefaultCredentials",request.Proxy!=null && request.Proxy.Credentials==CredentialCache.DefaultCredentials},
                    {"timeout",request.Timeout},{"readWriteTimeout",request.ReadWriteTimeout},{"userAgent",request.UserAgent}}));
            }
            else if (args[0]=="fetch")
            {
                // Real network, attended only (self-update rehearsal): the launcher's own download of one HTTPS address.
                byte[] raw=DistributionUpdater.Fetch(args[1]);
                Console.WriteLine(json.Serialize(new Dictionary<string,object> {
                    {"bytes",raw.Length},{"sha256",DistributionUpdater.Sha(raw)}}));
            }
            else throw new ArgumentException("unknown harness command");
            return 0;
        }
        catch (Exception error)
        {
            Console.Error.WriteLine(error.GetType().Name+": "+error.Message);
            return 2;
        }
    }
}
