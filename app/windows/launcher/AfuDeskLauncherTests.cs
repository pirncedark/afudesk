using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Net;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Text;
using System.Threading;
using AfuDeskLauncher;

namespace AfuDeskLauncherTests
{
    internal sealed class MockAppHandle : IAppProcessHandle
    {
        private readonly ManualResetEventSlim _exited = new ManualResetEventSlim(false);
        private FileStream _lockStream;
        private readonly object _sync = new object();

        public int Id { get; private set; }
        public string ExePath { get; private set; }

        public MockAppHandle(int id, string exePath)
        {
            Id = id;
            ExePath = exePath;
            if (File.Exists(exePath))
            {
                _lockStream = new FileStream(exePath, FileMode.Open, FileAccess.Read, FileShare.Read);
            }
        }

        public bool IsExited
        {
            get { return _exited.IsSet; }
        }

        public void SignalExit()
        {
            lock (_sync)
            {
                if (_lockStream != null)
                {
                    _lockStream.Dispose();
                    _lockStream = null;
                }
                _exited.Set();
            }
        }

        public bool WaitForExit(int timeoutMs)
        {
            return _exited.Wait(timeoutMs);
        }

        public void Dispose()
        {
            _exited.Dispose();
        }
    }

    internal sealed class MockProcessHost : IProcessHost
    {
        private readonly object _sync = new object();
        private readonly List<MockAppHandle> _handles = new List<MockAppHandle>();
        private int _nextPid = 1000;
        private int _failStartRemaining = 0;

        public int StartCount { get; private set; }
        public int StopCount { get; private set; }
        public bool StopFails { get; set; }
        public readonly ManualResetEventSlim SecondStartEvent = new ManualResetEventSlim(false);

        public void FailStartAttempts(int count)
        {
            lock (_sync)
            {
                _failStartRemaining = count;
            }
        }
        public MockAppHandle CurrentHandle
        {
            get
            {
                lock (_sync)
                {
                    for (int i = _handles.Count - 1; i >= 0; i--)
                    {
                        if (!_handles[i].IsExited) return _handles[i];
                    }
                    return null;
                }
            }
        }

        public IAppProcessHandle StartApp(string exePath, string workingDir, string arguments)
        {
            lock (_sync)
            {
                if (_failStartRemaining > 0)
                {
                    _failStartRemaining--;
                    throw new InvalidOperationException("Simulated transient launch failure");
                }
                StartCount++;
                MockAppHandle h = new MockAppHandle(++_nextPid, exePath);
                _handles.Add(h);
                if (StartCount >= 2)
                {
                    SecondStartEvent.Set();
                }
                return h;
            }
        }

        public IAppProcessHandle FindRunningApp(string exePath)
        {
            lock (_sync)
            {
                return CurrentHandle;
            }
        }

        public bool StopRunningApps(string exePath)
        {
            List<MockAppHandle> toStop;
            lock (_sync)
            {
                StopCount++;
                toStop = new List<MockAppHandle>(_handles);
            }
            foreach (MockAppHandle h in toStop)
            {
                h.SignalExit();
            }
            return !StopFails;
        }

        public void ReleaseAllLocks()
        {
            lock (_sync)
            {
                foreach (MockAppHandle h in _handles)
                {
                    h.SignalExit();
                }
            }
        }
    }

    internal sealed class LocalHttpServer : IDisposable
    {
        private readonly TcpListener _listener;
        private readonly Thread _thread;
        private volatile bool _running = true;
        private readonly Func<string, HttpResult> _handler;

        public string BaseUrl { get; private set; }

        public sealed class HttpResult
        {
            public int StatusCode;
            public string ContentType;
            public byte[] Body;

            public HttpResult(int statusCode, string contentType, byte[] body)
            {
                StatusCode = statusCode;
                ContentType = contentType;
                Body = body;
            }
        }

        public LocalHttpServer(Func<string, HttpResult> handler)
        {
            _handler = handler;
            _listener = new TcpListener(IPAddress.Loopback, 0);
            _listener.Start();
            int port = ((IPEndPoint)_listener.LocalEndpoint).Port;
            BaseUrl = "http://127.0.0.1:" + port;
            _thread = new Thread(ServeLoop);
            _thread.IsBackground = true;
            _thread.Start();
        }

        private void ServeLoop()
        {
            while (_running)
            {
                TcpClient client = null;
                try
                {
                    client = _listener.AcceptTcpClient();
                    HandleClient(client);
                }
                catch
                {
                    if (client != null)
                    {
                        try { client.Close(); }
                        catch { }
                    }
                    if (!_running) break;
                }
            }
        }

        private void HandleClient(TcpClient client)
        {
            using (client)
            using (NetworkStream stream = client.GetStream())
            {
                stream.ReadTimeout = 5000;
                StreamReader reader = new StreamReader(stream, Encoding.ASCII, false, 1024, true);
                string requestLine = reader.ReadLine();
                if (string.IsNullOrEmpty(requestLine)) return;
                string line;
                while (!string.IsNullOrEmpty(line = reader.ReadLine())) { }

                string[] parts = requestLine.Split(' ');
                string path = parts.Length >= 2 ? parts[1] : "/";
                HttpResult res = _handler(path);

                string statusText = res.StatusCode == 200 ? "OK" : "Error";
                string headers = string.Format(
                    "HTTP/1.1 {0} {1}\r\nContent-Type: {2}\r\nContent-Length: {3}\r\nConnection: close\r\n\r\n",
                    res.StatusCode,
                    statusText,
                    res.ContentType,
                    res.Body.Length);
                byte[] headerBytes = Encoding.ASCII.GetBytes(headers);
                stream.Write(headerBytes, 0, headerBytes.Length);
                if (res.Body.Length > 0)
                {
                    stream.Write(res.Body, 0, res.Body.Length);
                }
                stream.Flush();
            }
        }

        public void Dispose()
        {
            _running = false;
            try { _listener.Stop(); }
            catch { }
            try { _thread.Join(1000); }
            catch { }
        }
    }

    public static class TestRunner
    {
        private static void AssertTrue(bool cond, string message)
        {
            if (!cond) throw new Exception("Assertion failed: " + message);
        }

        private static void AssertEquals(string expected, string actual, string message)
        {
            if (!string.Equals(expected, actual, StringComparison.Ordinal))
            {
                throw new Exception(string.Format("{0} (expected='{1}', actual='{2}')", message, expected, actual));
            }
        }

        private static string CreateTempDir()
        {
            string dir = Path.Combine(Path.GetTempPath(), "afudesk_launcher_test_" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(dir);
            return dir;
        }

        private static void DeleteDirSafe(string dir)
        {
            try
            {
                if (Directory.Exists(dir)) Directory.Delete(dir, true);
            }
            catch { }
        }

        private static byte[] CreatePackageZip(Dictionary<string, string> files, out string sha256Hex)
        {
            string temp = CreateTempDir();
            try
            {
                string src = Path.Combine(temp, "src");
                string zipPath = Path.Combine(temp, "pkg.zip");
                Directory.CreateDirectory(src);
                foreach (KeyValuePair<string, string> kv in files)
                {
                    string target = Path.Combine(src, kv.Key);
                    Directory.CreateDirectory(Path.GetDirectoryName(target));
                    File.WriteAllText(target, kv.Value, Encoding.UTF8);
                }
                ZipFile.CreateFromDirectory(src, zipPath);
                sha256Hex = UpdateApplier.ComputeFileSha256(zipPath);
                return File.ReadAllBytes(zipPath);
            }
            finally
            {
                DeleteDirSafe(temp);
            }
        }

        private static string BuildReleaseJson(string tag, string baseUrl, long zipSize, bool draft, bool prerelease, bool includeSha)
        {
            string prefix = baseUrl + "/download/" + tag + "/";
            string shaBlock = includeSha
                ? string.Format(
                    @",{{""name"":""AfuDesk-windows-x64.zip.sha256"",""uploader"":{{""login"":""github-actions[bot]"",""id"":41898282}},""size"":91,""browser_download_url"":""{0}AfuDesk-windows-x64.zip.sha256""}}",
                    prefix)
                : string.Empty;

            return string.Format(
                @"{{""tag_name"":""{0}"",""draft"":{1},""prerelease"":{2},""assets"":[{{""url"":""https://api.github.com/repos/pirncedark/afudesk/releases/assets/1"",""id"":1,""name"":""AfuDesk-windows-x64.zip"",""label"":"""",""uploader"":{{""login"":""github-actions[bot]"",""id"":41898282,""type"":""Bot""}},""content_type"":""application/zip"",""state"":""uploaded"",""size"":{3},""browser_download_url"":""{4}AfuDesk-windows-x64.zip""}}{5}]}}",
                tag,
                draft ? "true" : "false",
                prerelease ? "true" : "false",
                zipSize,
                prefix,
                shaBlock);
        }

        private static void Test_ParseLatestRelease_GitHubNestedUploader_FindsZipAndSha()
        {
            string json = BuildReleaseJson("v1.10.23", "https://github.com/pirncedark/afudesk/releases", 20636244, false, false, true);
            ReleaseInfo info = ReleaseParser.ParseLatestRelease(json, "1.10.16");
            AssertTrue(info != null, "ReleaseInfo must not be null when uploader object precedes browser_download_url");
            AssertEquals("v1.10.23", info.TagName, "TagName");
            AssertEquals("1.10.23", info.Version, "Version");
            AssertEquals("https://github.com/pirncedark/afudesk/releases/download/v1.10.23/AfuDesk-windows-x64.zip", info.ZipUrl, "ZipUrl");
            AssertEquals("https://github.com/pirncedark/afudesk/releases/download/v1.10.23/AfuDesk-windows-x64.zip.sha256", info.ShaUrl, "ShaUrl");
            AssertTrue(info.ZipSize == 20636244, "ZipSize");
        }

        private static void Test_ParseLatestRelease_RejectsDraftPrereleaseMissingShaUntrustedUrlAndOlder()
        {
            string baseGitHub = "https://github.com/pirncedark/afudesk/releases";
            AssertTrue(ReleaseParser.ParseLatestRelease(BuildReleaseJson("v1.10.23", baseGitHub, 100, true, false, true), "1.10.16") == null, "Draft rejected");
            AssertTrue(ReleaseParser.ParseLatestRelease(BuildReleaseJson("v1.10.23", baseGitHub, 100, false, true, true), "1.10.16") == null, "Prerelease rejected");
            AssertTrue(ReleaseParser.ParseLatestRelease(BuildReleaseJson("v1.10.23", baseGitHub, 100, false, false, false), "1.10.16") == null, "Missing sha256 rejected");
            AssertTrue(ReleaseParser.ParseLatestRelease(BuildReleaseJson("v1.10.16", baseGitHub, 100, false, false, true), "1.10.16") == null, "Same version rejected");
            AssertTrue(ReleaseParser.ParseLatestRelease(BuildReleaseJson("v1.10.15", baseGitHub, 100, false, false, true), "1.10.16") == null, "Older version rejected");

            bool threw = false;
            try
            {
                ReleaseParser.ParseLatestRelease(BuildReleaseJson("v1.10.23", "https://evil.example.com/releases", 100, false, false, true), "1.10.16");
            }
            catch (InvalidDataException)
            {
                threw = true;
            }
            AssertTrue(threw, "Untrusted URL must throw InvalidDataException");
        }

        private static void Test_VersionComparer_NumericSemverAndPrereleaseRejection()
        {
            AssertTrue(VersionComparer.IsNewer("v1.10.23", "1.10.16"), "1.10.23 > 1.10.16");
            AssertTrue(VersionComparer.IsNewer("v1.10.23", "1.10.16+30"), "1.10.23 > 1.10.16+30");
            AssertTrue(!VersionComparer.IsNewer("v1.10.23", "1.10.23+37"), "1.10.23 == 1.10.23+37");
            AssertTrue(VersionComparer.IsNewer("v2.0.0", "1.99.99"), "2.0.0 > 1.99.99");
            AssertTrue(!VersionComparer.IsNewer("v1.10.24-rc.1", "1.10.23"), "Prerelease tag rejected");
            AssertTrue(!VersionComparer.IsNewer("invalid", "1.10.16"), "Invalid tag rejected");
        }

        private static void Test_StartupUpdate_IgnoresRecentLastCheckAndUpdatesFiles()
        {
            string appDir = CreateTempDir();
            try
            {
                File.WriteAllText(Path.Combine(appDir, "afudesk.exe"), "old-exe-1.10.16", Encoding.UTF8);
                Directory.CreateDirectory(Path.Combine(appDir, "data"));
                File.WriteAllText(Path.Combine(appDir, "data", "app.dat"), "old-data", Encoding.UTF8);
                long recentTs = DateTimeOffset.UtcNow.ToUnixTimeSeconds() - 5;
                File.WriteAllText(Path.Combine(appDir, "version.json"), "{\"version\":\"1.10.16\",\"last_check\":" + recentTs + "}", Encoding.UTF8);

                string sha;
                byte[] zipBytes = CreatePackageZip(new Dictionary<string, string>
                {
                    { "afudesk.exe", "new-exe-1.10.23" },
                    { "data\\app.dat", "new-data-1.10.23" },
                    { "AfuDeskLauncher.exe", "new-launcher-binary" }
                }, out sha);

                LocalHttpServer srv = null;
                srv = new LocalHttpServer(path =>
                {
                    if (path == "/releases/latest")
                    {
                        string json = BuildReleaseJson("v1.10.23", srv.BaseUrl, zipBytes.Length, false, false, true);
                        return new LocalHttpServer.HttpResult(200, "application/json", Encoding.UTF8.GetBytes(json));
                    }
                    if (path == "/download/v1.10.23/AfuDesk-windows-x64.zip")
                    {
                        return new LocalHttpServer.HttpResult(200, "application/zip", zipBytes);
                    }
                    if (path == "/download/v1.10.23/AfuDesk-windows-x64.zip.sha256")
                    {
                        return new LocalHttpServer.HttpResult(200, "text/plain", Encoding.UTF8.GetBytes(sha + "  AfuDesk-windows-x64.zip\n"));
                    }
                    return new LocalHttpServer.HttpResult(404, "text/plain", new byte[0]);
                });

                using (srv)
                {
                    MockProcessHost host = new MockProcessHost();
                    LauncherOptions opts = new LauncherOptions
                    {
                        SkipPayloadVersionCheck = true,
                        AppDir = appDir,
                        ApiUrl = srv.BaseUrl + "/releases/latest",
                        AllowedUrlPrefix = srv.BaseUrl + "/download/",
                        NoWatch = true
                    };
                    LauncherService svc = new LauncherService(opts, host);
                    svc.RunWithPeriodicChecks();
                    host.ReleaseAllLocks();

                    AssertEquals("new-exe-1.10.23", File.ReadAllText(Path.Combine(appDir, "afudesk.exe"), Encoding.UTF8), "Updated exe");
                    AssertEquals("new-data-1.10.23", File.ReadAllText(Path.Combine(appDir, "data", "app.dat"), Encoding.UTF8), "Updated data");
                    AssertEquals("new-launcher-binary", File.ReadAllText(Path.Combine(appDir, "AfuDeskLauncher.exe"), Encoding.UTF8), "Updated launcher");
                    string verJson = File.ReadAllText(Path.Combine(appDir, "version.json"), Encoding.UTF8);
                    AssertTrue(verJson.Contains("\"1.10.23\""), "version.json updated to 1.10.23");
                    AssertTrue(host.StartCount == 1, "App launched after update");
                }
            }
            finally
            {
                DeleteDirSafe(appDir);
            }
        }

        private static void Test_StartupUpdate_SupportsNestedAfuDeskZipLayout()
        {
            string appDir = CreateTempDir();
            try
            {
                File.WriteAllText(Path.Combine(appDir, "afudesk.exe"), "old-exe", Encoding.UTF8);
                File.WriteAllText(Path.Combine(appDir, "version.json"), "{\"version\":\"1.10.16\",\"last_check\":0}", Encoding.UTF8);

                string sha;
                byte[] zipBytes = CreatePackageZip(new Dictionary<string, string>
                {
                    { "AfuDesk\\afudesk.exe", "nested-new-exe" },
                    { "AfuDesk\\afudesk_kopru.dll", "nested-dll" }
                }, out sha);

                LocalHttpServer srv = null;
                srv = new LocalHttpServer(path =>
                {
                    if (path == "/releases/latest")
                    {
                        string json = BuildReleaseJson("v1.10.24", srv.BaseUrl, zipBytes.Length, false, false, true);
                        return new LocalHttpServer.HttpResult(200, "application/json", Encoding.UTF8.GetBytes(json));
                    }
                    if (path == "/download/v1.10.24/AfuDesk-windows-x64.zip")
                    {
                        return new LocalHttpServer.HttpResult(200, "application/zip", zipBytes);
                    }
                    if (path == "/download/v1.10.24/AfuDesk-windows-x64.zip.sha256")
                    {
                        return new LocalHttpServer.HttpResult(200, "text/plain", Encoding.UTF8.GetBytes(sha + "  AfuDesk-windows-x64.zip\n"));
                    }
                    return new LocalHttpServer.HttpResult(404, "text/plain", new byte[0]);
                });

                using (srv)
                {
                    MockProcessHost host = new MockProcessHost();
                    LauncherOptions opts = new LauncherOptions
                    {
                        SkipPayloadVersionCheck = true,
                        AppDir = appDir,
                        ApiUrl = srv.BaseUrl + "/releases/latest",
                        AllowedUrlPrefix = srv.BaseUrl + "/download/",
                        CheckOnce = true
                    };
                    UpdateCheckResult res = new LauncherService(opts, host).CheckAndUpdateOnce(true);
                    AssertTrue(res.Status == UpdateStatus.Updated, "Nested zip updated");
                    AssertEquals("nested-new-exe", File.ReadAllText(Path.Combine(appDir, "afudesk.exe"), Encoding.UTF8), "Nested exe extracted to root");
                    AssertEquals("nested-dll", File.ReadAllText(Path.Combine(appDir, "afudesk_kopru.dll"), Encoding.UTF8), "Nested dll extracted to root");
                }
            }
            finally
            {
                DeleteDirSafe(appDir);
            }
        }

        private static void Test_Update_RejectsSha256MismatchAndLeavesExistingAppIntact()
        {
            string appDir = CreateTempDir();
            try
            {
                File.WriteAllText(Path.Combine(appDir, "afudesk.exe"), "untouched-exe", Encoding.UTF8);
                File.WriteAllText(Path.Combine(appDir, "version.json"), "{\"version\":\"1.10.16\",\"last_check\":0}", Encoding.UTF8);

                string realSha;
                byte[] zipBytes = CreatePackageZip(new Dictionary<string, string>
                {
                    { "afudesk.exe", "tampered-exe" }
                }, out realSha);
                string wrongSha = new string('0', 64);

                LocalHttpServer srv = null;
                srv = new LocalHttpServer(path =>
                {
                    if (path == "/releases/latest")
                    {
                        string json = BuildReleaseJson("v1.10.23", srv.BaseUrl, zipBytes.Length, false, false, true);
                        return new LocalHttpServer.HttpResult(200, "application/json", Encoding.UTF8.GetBytes(json));
                    }
                    if (path == "/download/v1.10.23/AfuDesk-windows-x64.zip")
                    {
                        return new LocalHttpServer.HttpResult(200, "application/zip", zipBytes);
                    }
                    if (path == "/download/v1.10.23/AfuDesk-windows-x64.zip.sha256")
                    {
                        return new LocalHttpServer.HttpResult(200, "text/plain", Encoding.UTF8.GetBytes(wrongSha + "  AfuDesk-windows-x64.zip\n"));
                    }
                    return new LocalHttpServer.HttpResult(404, "text/plain", new byte[0]);
                });

                using (srv)
                {
                    MockProcessHost host = new MockProcessHost();
                    LauncherOptions opts = new LauncherOptions
                    {
                        SkipPayloadVersionCheck = true,
                        AppDir = appDir,
                        ApiUrl = srv.BaseUrl + "/releases/latest",
                        AllowedUrlPrefix = srv.BaseUrl + "/download/"
                    };
                    bool failed = false;
                    try
                    {
                        new LauncherService(opts, host).CheckAndUpdateOnce(true);
                    }
                    catch (InvalidDataException)
                    {
                        failed = true;
                    }
                    AssertTrue(failed, "SHA mismatch must fail");
                    AssertEquals("untouched-exe", File.ReadAllText(Path.Combine(appDir, "afudesk.exe"), Encoding.UTF8), "Original exe preserved");
                    AssertTrue(host.StopCount == 0, "Running app not stopped when SHA check fails");
                }
            }
            finally
            {
                DeleteDirSafe(appDir);
            }
        }

        private static void Test_ApplyDirectoryWithRollback_RestoresBackupOnPartialFailure()
        {
            string temp = CreateTempDir();
            try
            {
                string src = Path.Combine(temp, "src");
                string target = Path.Combine(temp, "target");
                string backup = Path.Combine(temp, "backup");
                Directory.CreateDirectory(src);
                Directory.CreateDirectory(target);

                File.WriteAllText(Path.Combine(target, "afudesk.exe"), "v1-exe", Encoding.UTF8);
                File.WriteAllText(Path.Combine(target, "data.bin"), "v1-data", Encoding.UTF8);

                File.WriteAllText(Path.Combine(src, "afudesk.exe"), "v2-exe", Encoding.UTF8);
                File.WriteAllText(Path.Combine(src, "data.bin"), "v2-data", Encoding.UTF8);
                File.WriteAllText(Path.Combine(src, "extra.dll"), "v2-extra", Encoding.UTF8);

                bool rolledBack = false;
                try
                {
                    UpdateApplier.ApplyDirectoryWithRollback(src, target, backup, (s, d) =>
                    {
                        if (d.EndsWith("data.bin", StringComparison.OrdinalIgnoreCase))
                        {
                            throw new IOException("Simulated locked file");
                        }
                        File.Copy(s, d, true);
                    });
                }
                catch (IOException)
                {
                    rolledBack = true;
                }

                AssertTrue(rolledBack, "Partial failure must throw after rollback");
                AssertEquals("v1-exe", File.ReadAllText(Path.Combine(target, "afudesk.exe"), Encoding.UTF8), "Exe rolled back to v1");
                AssertEquals("v1-data", File.ReadAllText(Path.Combine(target, "data.bin"), Encoding.UTF8), "Data rolled back to v1");
                AssertTrue(!File.Exists(Path.Combine(target, "extra.dll")), "Newly created file deleted on rollback");
            }
            finally
            {
                DeleteDirSafe(temp);
            }
        }

        private static void Test_ApplyDirectoryWithRollback_KeepsBackupWhenRestoreFails()
        {
            string temp = CreateTempDir();
            try
            {
                string src = Path.Combine(temp, "src");
                string target = Path.Combine(temp, "target");
                string backup = Path.Combine(temp, "backup");
                Directory.CreateDirectory(src);
                Directory.CreateDirectory(target);
                File.WriteAllText(Path.Combine(target, "afudesk.exe"), "v1-exe", Encoding.UTF8);
                File.WriteAllText(Path.Combine(target, "data.bin"), "v1-data", Encoding.UTF8);
                File.WriteAllText(Path.Combine(src, "afudesk.exe"), "v2-exe", Encoding.UTF8);
                File.WriteAllText(Path.Combine(src, "data.bin"), "v2-data", Encoding.UTF8);

                bool threw = false;
                // data.bin geri yuklenirken kilitli kalir: hedefi okuma-izni olmadan acik tut.
                FileStream locked = null;
                try
                {
                    try
                    {
                        UpdateApplier.ApplyDirectoryWithRollback(src, target, backup, (s, d) =>
                        {
                            if (d.EndsWith("data.bin", StringComparison.OrdinalIgnoreCase))
                            {
                                File.Copy(s, d, true);
                                locked = new FileStream(d, FileMode.Open, FileAccess.Read, FileShare.None);
                                throw new IOException("Simulated failure after lock");
                            }
                            File.Copy(s, d, true);
                        });
                    }
                    catch (IOException)
                    {
                        threw = true;
                    }
                    AssertTrue(threw, "Failure must propagate");
                    string pending = Path.Combine(target, UpdateApplier.TransactionDir, "backup", "data.bin");
                    AssertTrue(File.Exists(pending), "Failed restore must be kept as pending backup");
                    AssertEquals("v1-data", File.ReadAllText(pending, Encoding.UTF8), "Pending backup holds old data");
                    AssertEquals("v1-exe", File.ReadAllText(Path.Combine(target, "afudesk.exe"), Encoding.UTF8), "Other files restored despite one failure");
                    AssertTrue(UpdateApplier.CompletePendingRestore(target) == 1, "Still locked: one pending left");
                }
                finally
                {
                    if (locked != null) locked.Dispose();
                }
                AssertTrue(UpdateApplier.CompletePendingRestore(target) == 0, "Pending restore completes once unlocked");
                AssertEquals("v1-data", File.ReadAllText(Path.Combine(target, "data.bin"), Encoding.UTF8), "Data restored on next start");
                AssertTrue(!Directory.Exists(Path.Combine(target, UpdateApplier.PendingRestoreDirName)), "Pending dir removed");
            }
            finally
            {
                DeleteDirSafe(temp);
            }
        }

        private static void Test_BackupFailureLeavesInstallationUntouched()
        {
            string temp = CreateTempDir();
            try
            {
                string src = Directory.CreateDirectory(Path.Combine(temp, "src")).FullName;
                string target = Directory.CreateDirectory(Path.Combine(temp, "target")).FullName;
                string backup = Directory.CreateDirectory(Path.Combine(temp, "backup")).FullName;
                string exe = Path.Combine(target, "afudesk.exe");
                File.WriteAllText(exe, "installed");
                File.WriteAllText(Path.Combine(src, "afudesk.exe"), "update");
                File.WriteAllText(Path.Combine(backup, "afudesk.exe"), "partial");
                using (new FileStream(exe, FileMode.Open, FileAccess.Read, FileShare.None))
                {
                    bool failed = false;
                    try { UpdateApplier.ApplyDirectoryWithRollback(src, target, backup); }
                    catch (IOException) { failed = true; }
                    AssertTrue(failed, "Backup should fail before apply");
                }
                AssertTrue(UpdateApplier.CompletePendingRestore(target) == 0, "No pending restore");
                AssertEquals("installed", File.ReadAllText(exe), "Incomplete backup was never published");
            }
            finally { DeleteDirSafe(temp); }
        }

        private static void Test_PendingRestoreBlocksCheckUntilUnlocked()
        {
            string target = CreateTempDir();
            try
            {
                string pending = Directory.CreateDirectory(Path.Combine(target, UpdateApplier.PendingRestoreDirName)).FullName;
                string dll = Path.Combine(target, "data.dll");
                File.WriteAllText(Path.Combine(pending, "data.dll"), "original");
                File.WriteAllText(dll, "failed update");
                int requests = 0;
                using (var server = new LocalHttpServer(path =>
                {
                    Interlocked.Increment(ref requests);
                    return new LocalHttpServer.HttpResult(500, "text/plain", new byte[0]);
                }))
                {
                    var service = new LauncherService(new LauncherOptions { AppDir = target, ApiUrl = server.BaseUrl });
                    using (new FileStream(dll, FileMode.Open, FileAccess.Read, FileShare.None))
                    {
                        bool deferred = false;
                        try { service.CheckAndUpdateOnce(false); }
                        catch (IOException) { deferred = true; }
                        AssertTrue(deferred && requests == 0, "Incomplete restore defers the update before download");
                    }
                    try { service.CheckAndUpdateOnce(false); }
                    catch (WebException) { }
                    AssertTrue(requests == 1, "Unlocked restore allows next update check");
                    AssertEquals("original", File.ReadAllText(dll), "Pending file restored before check");
                    AssertTrue(!Directory.Exists(pending), "Old restore cannot overwrite a future update");
                }
            }
            finally { DeleteDirSafe(target); }
        }

        private static void Test_VerifyPayloadVersion_RejectsMismatchAndUnreadable()
        {
            string temp = CreateTempDir();
            try
            {
                File.WriteAllText(Path.Combine(temp, "afudesk.exe"), "fake", Encoding.UTF8);
                UpdateApplier.VerifyPayloadVersion(temp, "v1.10.24", p => "1.10.24");
                bool mismatch = false;
                try { UpdateApplier.VerifyPayloadVersion(temp, "v1.10.24", p => "1.10.23"); }
                catch (InvalidDataException) { mismatch = true; }
                AssertTrue(mismatch, "Old exe in newer-tagged package must be refused");
                bool unreadable = false;
                try { UpdateApplier.VerifyPayloadVersion(temp, "v1.10.24"); }
                catch (InvalidDataException) { unreadable = true; }
                AssertTrue(unreadable, "Exe without version info must be refused");
            }
            finally
            {
                DeleteDirSafe(temp);
            }
        }

        private static void Test_StopRunningFails_UpdateIsPostponed()
        {
            string appDir = CreateTempDir();
            try
            {
                File.WriteAllText(Path.Combine(appDir, "afudesk.exe"), "old-exe-1.10.16", Encoding.UTF8);
                string sha;
                byte[] zipBytes = CreatePackageZip(new Dictionary<string, string>
                {
                    { "afudesk.exe", "new-exe-1.10.23" }
                }, out sha);

                LocalHttpServer srv = null;
                srv = new LocalHttpServer(path =>
                {
                    if (path == "/releases/latest")
                    {
                        string json = BuildReleaseJson("v1.10.23", srv.BaseUrl, zipBytes.Length, false, false, true);
                        return new LocalHttpServer.HttpResult(200, "application/json", Encoding.UTF8.GetBytes(json));
                    }
                    if (path == "/download/v1.10.23/AfuDesk-windows-x64.zip")
                    {
                        return new LocalHttpServer.HttpResult(200, "application/zip", zipBytes);
                    }
                    if (path == "/download/v1.10.23/AfuDesk-windows-x64.zip.sha256")
                    {
                        return new LocalHttpServer.HttpResult(200, "text/plain", Encoding.UTF8.GetBytes(sha + "  AfuDesk-windows-x64.zip"+(char)10));
                    }
                    return new LocalHttpServer.HttpResult(404, "text/plain", new byte[0]);
                });

                using (srv)
                {
                    MockProcessHost host = new MockProcessHost();
                    host.StopFails = true;
                    LauncherOptions opts = new LauncherOptions
                    {
                        SkipPayloadVersionCheck = true,
                        AppDir = appDir,
                        ApiUrl = srv.BaseUrl + "/releases/latest",
                        AllowedUrlPrefix = srv.BaseUrl + "/download/",
                        NoWatch = true
                    };
                    LauncherService svc = new LauncherService(opts, host);
                    bool postponed = false;
                    try { svc.CheckAndUpdateOnce(true); }
                    catch (InvalidOperationException) { postponed = true; }
                    AssertTrue(postponed, "Update must be postponed when app cannot be stopped");
                    AssertEquals("old-exe-1.10.16", File.ReadAllText(Path.Combine(appDir, "afudesk.exe"), Encoding.UTF8), "Exe untouched when stop fails");
                }
            }
            finally
            {
                DeleteDirSafe(appDir);
            }
        }

        private static void Test_PeriodicCheck_WhileAppRunning_DownloadsStopsReplacesAndRestarts()
        {
            string appDir = CreateTempDir();
            try
            {
                File.WriteAllText(Path.Combine(appDir, "afudesk.exe"), "running-v1.10.16", Encoding.UTF8);
                File.WriteAllText(Path.Combine(appDir, "version.json"), "{\"version\":\"1.10.16\",\"last_check\":0}", Encoding.UTF8);

                string sha;
                byte[] zipBytes = CreatePackageZip(new Dictionary<string, string>
                {
                    { "afudesk.exe", "updated-v1.10.23" }
                }, out sha);

                int phase = 0; // 0 = serve 1.10.16, 1 = serve 1.10.23
                LocalHttpServer srv = null;
                srv = new LocalHttpServer(path =>
                {
                    if (path == "/releases/latest")
                    {
                        string tag = Volatile.Read(ref phase) == 0 ? "v1.10.16" : "v1.10.23";
                        string json = BuildReleaseJson(tag, srv.BaseUrl, zipBytes.Length, false, false, true);
                        return new LocalHttpServer.HttpResult(200, "application/json", Encoding.UTF8.GetBytes(json));
                    }
                    if (path == "/download/v1.10.23/AfuDesk-windows-x64.zip")
                    {
                        return new LocalHttpServer.HttpResult(200, "application/zip", zipBytes);
                    }
                    if (path == "/download/v1.10.23/AfuDesk-windows-x64.zip.sha256")
                    {
                        return new LocalHttpServer.HttpResult(200, "text/plain", Encoding.UTF8.GetBytes(sha + "  AfuDesk-windows-x64.zip\n"));
                    }
                    return new LocalHttpServer.HttpResult(404, "text/plain", new byte[0]);
                });

                using (srv)
                {
                    MockProcessHost host = new MockProcessHost();
                    LauncherOptions opts = new LauncherOptions
                    {
                        SkipPayloadVersionCheck = true,
                        AppDir = appDir,
                        ApiUrl = srv.BaseUrl + "/releases/latest",
                        AllowedUrlPrefix = srv.BaseUrl + "/download/",
                        CheckIntervalMs = 150
                    };
                    LauncherService svc = new LauncherService(opts, host);

                    using (CancellationTokenSource cts = new CancellationTokenSource())
                    {
                        Thread runner = new Thread(() => svc.RunWithPeriodicChecks(cts.Token));
                        runner.IsBackground = true;
                        runner.Start();

                        // Switch server to v1.10.23 once initial launch happened
                        DateTime deadline = DateTime.UtcNow.AddSeconds(10);
                        while (host.StartCount < 1 && DateTime.UtcNow < deadline) Thread.Sleep(20);
                        AssertTrue(host.StartCount == 1, "Initial app started");
                        Volatile.Write(ref phase, 1);

                        AssertTrue(host.SecondStartEvent.Wait(8000), "Periodic check must update and restart app");
                        AssertTrue(host.StopCount >= 1, "Running app lock must be stopped before replace");
                        AssertEquals("updated-v1.10.23", File.ReadAllText(Path.Combine(appDir, "afudesk.exe"), Encoding.UTF8), "Updated exe on disk");

                        // Signal the restarted app exited; launcher should exit cleanly without cancellation
                        host.ReleaseAllLocks();
                        AssertTrue(runner.Join(5000), "Launcher should exit once watched app exits");
                    }
                }
            }
            finally
            {
                DeleteDirSafe(appDir);
            }
        }

        private static void Test_OfflineOrHttp500_StillLaunchesExistingApp()
        {
            string appDir = CreateTempDir();
            try
            {
                File.WriteAllText(Path.Combine(appDir, "afudesk.exe"), "existing-exe", Encoding.UTF8);
                File.WriteAllText(Path.Combine(appDir, "version.json"), "{\"version\":\"1.10.16\",\"last_check\":0}", Encoding.UTF8);

                using (LocalHttpServer srv = new LocalHttpServer(_ =>
                    new LocalHttpServer.HttpResult(500, "text/plain", Encoding.UTF8.GetBytes("Server Error"))))
                {
                    MockProcessHost host = new MockProcessHost();
                    LauncherOptions opts = new LauncherOptions
                    {
                        SkipPayloadVersionCheck = true,
                        AppDir = appDir,
                        ApiUrl = srv.BaseUrl + "/releases/latest",
                        AllowedUrlPrefix = srv.BaseUrl + "/download/",
                        NoWatch = true
                    };
                    new LauncherService(opts, host).RunWithPeriodicChecks();
                    host.ReleaseAllLocks();

                    AssertTrue(host.StartCount == 1, "App still launched on HTTP 500");
                    AssertEquals("existing-exe", File.ReadAllText(Path.Combine(appDir, "afudesk.exe"), Encoding.UTF8), "Existing exe intact");
                    string log = File.ReadAllText(Path.Combine(appDir, "launcher.log"), Encoding.UTF8);
                    AssertTrue(log.Contains("[ERROR]"), "Error logged to launcher.log");
                }
            }
            finally
            {
                DeleteDirSafe(appDir);
            }
        }

        private static void Test_ConsecutiveUpdates_WhileLauncherOldLocked_Succeeds()
        {
            string appDir = CreateTempDir();
            try
            {
                File.WriteAllText(Path.Combine(appDir, "afudesk.exe"), "old-exe-1.10.16", Encoding.UTF8);
                File.WriteAllText(Path.Combine(appDir, "AfuDeskLauncher.exe"), "old-launcher-v1", Encoding.UTF8);
                string oldFile = Path.Combine(appDir, "AfuDeskLauncher.exe.old");
                File.WriteAllText(oldFile, "locked-previous-old-launcher", Encoding.UTF8);
                File.WriteAllText(Path.Combine(appDir, "version.json"), "{\"version\":\"1.10.16\",\"last_check\":0}", Encoding.UTF8);

                string sha;
                byte[] zipBytes = CreatePackageZip(new Dictionary<string, string>
                {
                    { "afudesk.exe", "new-exe-1.10.24" },
                    { "AfuDeskLauncher.exe", "new-launcher-v2" }
                }, out sha);

                LocalHttpServer srv = null;
                srv = new LocalHttpServer(path =>
                {
                    if (path == "/releases/latest")
                    {
                        string json = BuildReleaseJson("v1.10.24", srv.BaseUrl, zipBytes.Length, false, false, true);
                        return new LocalHttpServer.HttpResult(200, "application/json", Encoding.UTF8.GetBytes(json));
                    }
                    if (path == "/download/v1.10.24/AfuDesk-windows-x64.zip")
                    {
                        return new LocalHttpServer.HttpResult(200, "application/zip", zipBytes);
                    }
                    if (path == "/download/v1.10.24/AfuDesk-windows-x64.zip.sha256")
                    {
                        return new LocalHttpServer.HttpResult(200, "text/plain", Encoding.UTF8.GetBytes(sha + "  AfuDesk-windows-x64.zip\n"));
                    }
                    return new LocalHttpServer.HttpResult(404, "text/plain", new byte[0]);
                });

                using (srv)
                {
                    using (new FileStream(oldFile, FileMode.Open, FileAccess.Read, FileShare.Read))
                    {
                        MockProcessHost host = new MockProcessHost();
                        LauncherOptions opts = new LauncherOptions
                        {
                            SkipPayloadVersionCheck = true,
                            AppDir = appDir,
                            ApiUrl = srv.BaseUrl + "/releases/latest",
                            AllowedUrlPrefix = srv.BaseUrl + "/download/"
                        };
                        UpdateCheckResult res = new LauncherService(opts, host).CheckAndUpdateOnce(true);
                        AssertTrue(res.Status == UpdateStatus.Updated, "Update must succeed even when .old is locked");
                        AssertEquals("new-exe-1.10.24", File.ReadAllText(Path.Combine(appDir, "afudesk.exe"), Encoding.UTF8), "Updated exe");
                        AssertEquals("new-launcher-v2", File.ReadAllText(Path.Combine(appDir, "AfuDeskLauncher.exe"), Encoding.UTF8), "Updated launcher");
                        AssertTrue(Directory.GetFiles(appDir, "AfuDeskLauncher.exe.old*").Length >= 2, "Unique .old fallback created while primary .old locked");
                    }

                    UpdateApplier.CleanupOldLaunchers(appDir);
                    AssertTrue(Directory.GetFiles(appDir, "AfuDeskLauncher.exe.old*").Length == 0, "CleanupOldLaunchers removes all .old* files once unlocked");
                }
            }
            finally
            {
                DeleteDirSafe(appDir);
            }
        }
        private static void Test_ParseOptions_Defaults30MinAndParsesOverrides()
        {
            LauncherOptions defaults = Program.ParseOptions("C:\\App", new string[0]);
            AssertTrue(defaults.CheckIntervalMs == 30 * 60 * 1000, "Default check interval must be 30 minutes");
            AssertTrue(!defaults.NoWatch && !defaults.CheckOnce && !defaults.SkipStartupCheck, "Default flags false");

            LauncherOptions custom = Program.ParseOptions("C:\\App", new[]
            {
                "--check-interval-ms=45000",
                "--skip-startup-check",
                "--no-watch",
                "--arka-plan",
                "hello world"
            });
            AssertTrue(custom.CheckIntervalMs == 45000, "Custom interval parsed");
            AssertTrue(custom.SkipStartupCheck, "SkipStartupCheck parsed");
            AssertTrue(custom.NoWatch, "NoWatch parsed");
            AssertEquals("--arka-plan \"hello world\"", custom.ForwardedArgs, "Forwarded args quoted properly");
        }

        [System.Runtime.InteropServices.DllImport("shell32.dll", CharSet = System.Runtime.InteropServices.CharSet.Unicode)]
        private static extern IntPtr CommandLineToArgvW(string commandLine, out int count);

        [System.Runtime.InteropServices.DllImport("kernel32.dll")]
        private static extern IntPtr LocalFree(IntPtr memory);

        private static void Test_ForwardedArgumentsRoundTrip()
        {
            string[] args = { @"C:\App Files\", "after", "", @"one\""two", @"three\\""four", "tab\there" };
            string command = "app.exe " + Program.ParseOptions("C:\\App", args).ForwardedArgs;
            int count;
            IntPtr argv = CommandLineToArgvW(command, out count);
            try
            {
                AssertTrue(argv != IntPtr.Zero && count == args.Length + 1, "Forwarded argument boundaries");
                for (int i = 0; i < args.Length; i++)
                {
                    IntPtr value = System.Runtime.InteropServices.Marshal.ReadIntPtr(argv, (i + 1) * IntPtr.Size);
                    AssertEquals(args[i], System.Runtime.InteropServices.Marshal.PtrToStringUni(value), "Forwarded argument " + i);
                }
            }
            finally { LocalFree(argv); }
        }

        private static void Test_ParseLatestRelease_RejectsUserinfoAndPathTraversalUrls()
        {
            string userinfoJson = @"{""tag_name"":""v1.10.25"",""draft"":false,""prerelease"":false,""assets"":[{""name"":""AfuDesk-windows-x64.zip"",""size"":100,""browser_download_url"":""https://github.com@evil.example/pirncedark/afudesk/releases/download/v1.10.25/AfuDesk-windows-x64.zip""},{""name"":""AfuDesk-windows-x64.zip.sha256"",""size"":91,""browser_download_url"":""https://github.com/pirncedark/afudesk/releases/download/v1.10.25/AfuDesk-windows-x64.zip.sha256""}]}";
            bool threwUserinfo = false;
            try { ReleaseParser.ParseLatestRelease(userinfoJson, "1.10.16"); }
            catch (InvalidDataException) { threwUserinfo = true; }
            AssertTrue(threwUserinfo, "Userinfo URL must be rejected");

            string traversalJson = @"{""tag_name"":""v1.10.25"",""draft"":false,""prerelease"":false,""assets"":[{""name"":""AfuDesk-windows-x64.zip"",""size"":100,""browser_download_url"":""https://github.com/pirncedark/afudesk/releases/download/../../../other/repo/releases/download/v1/AfuDesk-windows-x64.zip""},{""name"":""AfuDesk-windows-x64.zip.sha256"",""size"":91,""browser_download_url"":""https://github.com/pirncedark/afudesk/releases/download/v1.10.25/AfuDesk-windows-x64.zip.sha256""}]}";
            bool threwTraversal = false;
            try { ReleaseParser.ParseLatestRelease(traversalJson, "1.10.16"); }
            catch (InvalidDataException) { threwTraversal = true; }
            AssertTrue(threwTraversal, "Path traversal URL must be rejected");
        }

        private static void Test_ApplyDirectoryWithRollback_RestoresLockedLauncherOnPartialFailure()
        {
            string temp = CreateTempDir();
            try
            {
                string src = Path.Combine(temp, "src");
                string target = Path.Combine(temp, "target");
                string backup = Path.Combine(temp, "backup");
                Directory.CreateDirectory(src);
                Directory.CreateDirectory(target);

                string targetLauncher = Path.Combine(target, "AfuDeskLauncher.exe");
                File.WriteAllText(Path.Combine(target, "afudesk.exe"), "v1-exe", Encoding.UTF8);
                File.WriteAllText(targetLauncher, "v1-launcher", Encoding.UTF8);
                File.WriteAllText(Path.Combine(target, "data.bin"), "v1-data", Encoding.UTF8);

                File.WriteAllText(Path.Combine(src, "afudesk.exe"), "v2-exe", Encoding.UTF8);
                File.WriteAllText(Path.Combine(src, "AfuDeskLauncher.exe"), "v2-launcher", Encoding.UTF8);
                File.WriteAllText(Path.Combine(src, "data.bin"), "v2-data", Encoding.UTF8);
                File.WriteAllText(Path.Combine(src, "extra.dll"), "v2-extra", Encoding.UTF8);

                bool rolledBack = false;
                using (new FileStream(targetLauncher, FileMode.Open, FileAccess.Read, FileShare.Read | FileShare.Delete))
                {
                    try
                    {
                        UpdateApplier.ApplyDirectoryWithRollback(src, target, backup, (s, d) =>
                        {
                            if (d.EndsWith("data.bin", StringComparison.OrdinalIgnoreCase))
                            {
                                throw new IOException("Simulated failure after launcher move");
                            }
                            File.Copy(s, d, true);
                        });
                    }
                    catch (IOException)
                    {
                        rolledBack = true;
                    }
                }

                AssertTrue(rolledBack, "Partial failure with locked launcher must roll back");
                AssertEquals("v1-exe", File.ReadAllText(Path.Combine(target, "afudesk.exe"), Encoding.UTF8), "Exe rolled back");
                AssertEquals("v1-launcher", File.ReadAllText(targetLauncher, Encoding.UTF8), "Locked launcher moved back cleanly");
                AssertEquals("v1-data", File.ReadAllText(Path.Combine(target, "data.bin"), Encoding.UTF8), "Data rolled back");
                AssertTrue(!File.Exists(Path.Combine(target, "extra.dll")), "Created file deleted");
                AssertTrue(Directory.GetFiles(target, "AfuDeskLauncher.exe.old*").Length == 0, "No leftover .old launcher after rollback");
            }
            finally
            {
                DeleteDirSafe(temp);
            }
        }

        private static void Test_PeriodicCheck_RollbackAfterStop_RestartsOldApp()
        {
            string appDir = CreateTempDir();
            try
            {
                File.WriteAllText(Path.Combine(appDir, "afudesk.exe"), "v1-exe", Encoding.UTF8);
                File.WriteAllText(Path.Combine(appDir, "data.bin"), "v1-data", Encoding.UTF8);
                File.WriteAllText(Path.Combine(appDir, "version.json"), "{\"version\":\"1.10.16\",\"last_check\":0}", Encoding.UTF8);

                string sha;
                byte[] zipBytes = CreatePackageZip(new Dictionary<string, string>
                {
                    { "afudesk.exe", "v2-exe" },
                    { "data.bin", "v2-data" }
                }, out sha);

                int phase = 0;
                LocalHttpServer srv = null;
                srv = new LocalHttpServer(path =>
                {
                    if (path == "/releases/latest")
                    {
                        string tag = Volatile.Read(ref phase) == 0 ? "v1.10.16" : "v1.10.25";
                        string json = BuildReleaseJson(tag, srv.BaseUrl, zipBytes.Length, false, false, true);
                        return new LocalHttpServer.HttpResult(200, "application/json", Encoding.UTF8.GetBytes(json));
                    }
                    if (path == "/download/v1.10.25/AfuDesk-windows-x64.zip")
                    {
                        return new LocalHttpServer.HttpResult(200, "application/zip", zipBytes);
                    }
                    if (path == "/download/v1.10.25/AfuDesk-windows-x64.zip.sha256")
                    {
                        return new LocalHttpServer.HttpResult(200, "text/plain", Encoding.UTF8.GetBytes(sha + "  AfuDesk-windows-x64.zip\n"));
                    }
                    return new LocalHttpServer.HttpResult(404, "text/plain", new byte[0]);
                });

                using (srv)
                {
                    MockProcessHost host = new MockProcessHost();
                    LauncherOptions opts = new LauncherOptions
                    {
                        SkipPayloadVersionCheck = true,
                        AppDir = appDir,
                        ApiUrl = srv.BaseUrl + "/releases/latest",
                        AllowedUrlPrefix = srv.BaseUrl + "/download/",
                        CheckIntervalMs = 150,
                        FileCopier = (s, d) =>
                        {
                            if (d.EndsWith("data.bin", StringComparison.OrdinalIgnoreCase))
                            {
                                throw new UnauthorizedAccessException("Simulated locked data file");
                            }
                            File.Copy(s, d, true);
                        }
                    };
                    LauncherService svc = new LauncherService(opts, host);
                    using (CancellationTokenSource cts = new CancellationTokenSource())
                    {
                        Thread runner = new Thread(() => svc.RunWithPeriodicChecks(cts.Token));
                        runner.IsBackground = true;
                        runner.Start();

                        DateTime deadline = DateTime.UtcNow.AddSeconds(10);
                        while (host.StartCount < 1 && DateTime.UtcNow < deadline) Thread.Sleep(20);
                        AssertTrue(host.StartCount == 1, "Initial app started");
                        Volatile.Write(ref phase, 1);

                        AssertTrue(host.SecondStartEvent.Wait(10000), "Rolled-back app must be restarted after periodic update failure");
                        cts.Cancel();
                        host.ReleaseAllLocks();
                        AssertTrue(runner.Join(5000), "Runner exited cleanly");

                        AssertEquals("v1-exe", File.ReadAllText(Path.Combine(appDir, "afudesk.exe"), Encoding.UTF8), "Exe remained rolled back to v1");
                        AssertEquals("v1-data", File.ReadAllText(Path.Combine(appDir, "data.bin"), Encoding.UTF8), "Data remained rolled back to v1");
                        string log = File.ReadAllText(Path.Combine(appDir, "launcher.log"), Encoding.UTF8);
                        AssertTrue(log.Contains("[PERIODIC ERROR]"), "Periodic failure logged");
                    }
                }
            }
            finally
            {
                DeleteDirSafe(appDir);
            }
        }

        private static void Test_PeriodicCheck_StartAppThrowsOnceAfterUpdate_RecoversWithoutObjectDisposed()
        {
            string appDir = CreateTempDir();
            try
            {
                File.WriteAllText(Path.Combine(appDir, "afudesk.exe"), "v1-exe", Encoding.UTF8);
                File.WriteAllText(Path.Combine(appDir, "version.json"), "{\"version\":\"1.10.16\",\"last_check\":0}", Encoding.UTF8);

                string sha;
                byte[] zipBytes = CreatePackageZip(new Dictionary<string, string>
                {
                    { "afudesk.exe", "v2-exe" }
                }, out sha);

                int phase = 0;
                LocalHttpServer srv = null;
                srv = new LocalHttpServer(path =>
                {
                    if (path == "/releases/latest")
                    {
                        string tag = Volatile.Read(ref phase) == 0 ? "v1.10.16" : "v1.10.25";
                        string json = BuildReleaseJson(tag, srv.BaseUrl, zipBytes.Length, false, false, true);
                        return new LocalHttpServer.HttpResult(200, "application/json", Encoding.UTF8.GetBytes(json));
                    }
                    if (path == "/download/v1.10.25/AfuDesk-windows-x64.zip")
                    {
                        return new LocalHttpServer.HttpResult(200, "application/zip", zipBytes);
                    }
                    if (path == "/download/v1.10.25/AfuDesk-windows-x64.zip.sha256")
                    {
                        return new LocalHttpServer.HttpResult(200, "text/plain", Encoding.UTF8.GetBytes(sha + "  AfuDesk-windows-x64.zip\n"));
                    }
                    return new LocalHttpServer.HttpResult(404, "text/plain", new byte[0]);
                });

                using (srv)
                {
                    MockProcessHost host = new MockProcessHost();
                    LauncherOptions opts = new LauncherOptions
                    {
                        SkipPayloadVersionCheck = true,
                        AppDir = appDir,
                        ApiUrl = srv.BaseUrl + "/releases/latest",
                        AllowedUrlPrefix = srv.BaseUrl + "/download/",
                        CheckIntervalMs = 150
                    };
                    LauncherService svc = new LauncherService(opts, host);
                    Exception unhandled = null;
                    using (CancellationTokenSource cts = new CancellationTokenSource())
                    {
                        Thread runner = new Thread(() =>
                        {
                            try { svc.RunWithPeriodicChecks(cts.Token); }
                            catch (Exception ex) { unhandled = ex; }
                        });
                        runner.IsBackground = true;
                        runner.Start();

                        DateTime deadline = DateTime.UtcNow.AddSeconds(10);
                        while (host.StartCount < 1 && DateTime.UtcNow < deadline) Thread.Sleep(20);
                        AssertTrue(host.StartCount == 1, "Initial app started");
                        host.FailStartAttempts(1);
                        Volatile.Write(ref phase, 1);

                        AssertTrue(host.SecondStartEvent.Wait(8000), "App must still recover and restart after one StartApp failure");
                        cts.Cancel();
                        host.ReleaseAllLocks();
                        AssertTrue(runner.Join(5000), "Runner exited cleanly");
                        AssertTrue(unhandled == null, "No unhandled ObjectDisposedException allowed: " + (unhandled != null ? unhandled.ToString() : ""));
                        AssertEquals("v2-exe", File.ReadAllText(Path.Combine(appDir, "afudesk.exe"), Encoding.UTF8), "Updated exe active");
                    }
                }
            }
            finally
            {
                DeleteDirSafe(appDir);
            }
        }

        private static void Test_SkipStartupCheck_CleansOldLauncherAndLaunchesWithoutApiCall()
        {
            string appDir = CreateTempDir();
            try
            {
                File.WriteAllText(Path.Combine(appDir, "afudesk.exe"), "current-exe", Encoding.UTF8);
                File.WriteAllText(Path.Combine(appDir, "AfuDeskLauncher.exe.old"), "stale-old-launcher", Encoding.UTF8);

                int apiCalls = 0;
                using (LocalHttpServer srv = new LocalHttpServer(_ =>
                {
                    Interlocked.Increment(ref apiCalls);
                    return new LocalHttpServer.HttpResult(500, "text/plain", new byte[0]);
                }))
                {
                    MockProcessHost host = new MockProcessHost();
                    LauncherOptions opts = new LauncherOptions
                    {
                        SkipPayloadVersionCheck = true,
                        AppDir = appDir,
                        ApiUrl = srv.BaseUrl + "/releases/latest",
                        AllowedUrlPrefix = srv.BaseUrl + "/download/",
                        SkipStartupCheck = true,
                        NoWatch = true
                    };
                    new LauncherService(opts, host).RunWithPeriodicChecks();
                    host.ReleaseAllLocks();

                    AssertTrue(apiCalls == 0, "API must not be called on startup when SkipStartupCheck is true");
                    AssertTrue(host.StartCount == 1, "App launched immediately");
                    AssertTrue(!File.Exists(Path.Combine(appDir, "AfuDeskLauncher.exe.old")), "Stale .old launcher cleaned up");
                }
            }
            finally
            {
                DeleteDirSafe(appDir);
            }
        }
        private static void Test_RunCheckOnce_ReturnsNonZeroOnErrorAndZeroOnSuccess()
        {
            string appDir = CreateTempDir();
            try
            {
                File.WriteAllText(Path.Combine(appDir, "version.json"), "{\"version\":\"9.9.9\",\"last_check\":0}", Encoding.UTF8);
                int status = 500;
                using (var server = new LocalHttpServer(_ => status == 200
                    ? new LocalHttpServer.HttpResult(200, "application/json", Encoding.UTF8.GetBytes("{\"tag_name\":\"v1.0.0\",\"draft\":false,\"prerelease\":false,\"assets\":[]}"))
                    : new LocalHttpServer.HttpResult(500, "text/plain", new byte[0])))
                {
                    var service = new LauncherService(new LauncherOptions { AppDir = appDir, ApiUrl = server.BaseUrl, ApiTimeoutMs = 3000 });
                    AssertEquals("1", Program.RunCheckOnce(service).ToString(), "Failed check-once must return non-zero exit code");
                    status = 200;
                    AssertEquals("0", Program.RunCheckOnce(service).ToString(), "Successful check-once must return zero exit code");
                }
            }
            finally { DeleteDirSafe(appDir); }
        }

        private static void CopyDirectoryRecursive(string srcDir, string dstDir)
        {
            Directory.CreateDirectory(dstDir);
            foreach (string file in Directory.GetFiles(srcDir, "*", SearchOption.AllDirectories))
            {
                string normalizedSrc = Path.GetFullPath(srcDir).TrimEnd('\\', '/');
                string rel = Path.GetFullPath(file).Substring(normalizedSrc.Length + 1);
                string dst = Path.Combine(dstDir, rel);
                Directory.CreateDirectory(Path.GetDirectoryName(dst));
                File.Copy(file, dst, true);
            }
        }

        private static void Test_Startup_DefersLaunchUntilPendingRestoreCompletes()
        {
            string appDir = CreateTempDir();
            try
            {
                string backups = Path.Combine(appDir, UpdateApplier.TransactionDir, "backup");
                Directory.CreateDirectory(backups);
                File.WriteAllText(Path.Combine(backups, "data.dll"), "v1-data", Encoding.UTF8);
                File.WriteAllText(Path.Combine(appDir, "afudesk.exe"), "v1-exe", Encoding.UTF8);
                string dll = Path.Combine(appDir, "data.dll");
                File.WriteAllText(dll, "v2-data", Encoding.UTF8);

                using (var srv = new LocalHttpServer(_ => new LocalHttpServer.HttpResult(500, "text/plain", new byte[0])))
                {
                    // NoWatch mode: locked pending restore must NOT hang and must NOT start mismatched exe+dll.
                    using (new FileStream(dll, FileMode.Open, FileAccess.Read, FileShare.None))
                    {
                        MockProcessHost hostNoWatch = new MockProcessHost();
                        LauncherOptions optsNoWatch = new LauncherOptions
                        {
                            AppDir = appDir,
                            ApiUrl = srv.BaseUrl + "/releases/latest",
                            SkipStartupCheck = true,
                            NoWatch = true
                        };
                        new LauncherService(optsNoWatch, hostNoWatch).RunWithPeriodicChecks();
                        AssertTrue(hostNoWatch.StartCount == 0, "App must not start while pending restore DLL is locked (NoWatch)");
                    }

                    // Recreate locked pending restore and verify watch mode waits until unlocked, restores, then starts.
                    Directory.CreateDirectory(backups);
                    File.WriteAllText(Path.Combine(backups, "data.dll"), "v1-data", Encoding.UTF8);
                    File.WriteAllText(dll, "v2-data", Encoding.UTF8);

                    MockProcessHost host = new MockProcessHost();
                    LauncherOptions opts = new LauncherOptions
                    {
                        AppDir = appDir,
                        ApiUrl = srv.BaseUrl + "/releases/latest",
                        SkipStartupCheck = true,
                        CheckIntervalMs = 200
                    };
                    LauncherService svc = new LauncherService(opts, host);
                    FileStream lockStream = new FileStream(dll, FileMode.Open, FileAccess.Read, FileShare.None);
                    using (CancellationTokenSource cts = new CancellationTokenSource())
                    {
                        Thread runner = new Thread(() => svc.RunWithPeriodicChecks(cts.Token));
                        runner.IsBackground = true;
                        runner.Start();
                        try
                        {
                            Thread.Sleep(700);
                            AssertTrue(host.StartCount == 0, "App must remain deferred while DLL is locked on startup");
                        }
                        finally
                        {
                            lockStream.Dispose();
                        }

                        DateTime deadline = DateTime.UtcNow.AddSeconds(10);
                        while (host.StartCount < 1 && DateTime.UtcNow < deadline) Thread.Sleep(25);
                        cts.Cancel();
                        host.ReleaseAllLocks();
                        AssertTrue(runner.Join(5000), "Launcher exited cleanly");
                        AssertTrue(host.StartCount == 1, "App started once pending restore completed");
                        AssertEquals("v1-data", File.ReadAllText(dll, Encoding.UTF8), "DLL restored before startup launch");
                    }
                }
            }
            finally { DeleteDirSafe(appDir); }
        }

        private static void Test_PeriodicCheck_DefersRestartUntilPendingRestoreCompletes()
        {
            string appDir = CreateTempDir();
            try
            {
                string dll = Path.Combine(appDir, "data.dll");
                File.WriteAllText(Path.Combine(appDir, "afudesk.exe"), "v1-exe", Encoding.UTF8);
                File.WriteAllText(dll, "v1-data", Encoding.UTF8);
                File.WriteAllText(Path.Combine(appDir, "version.json"), "{\"version\":\"1.10.16\",\"last_check\":0}", Encoding.UTF8);

                string sha;
                byte[] zipBytes = CreatePackageZip(new Dictionary<string, string>
                {
                    { "afudesk.exe", "v2-exe" },
                    { "data.dll", "v2-data" }
                }, out sha);

                int phase = 0;
                LocalHttpServer srv = null;
                srv = new LocalHttpServer(path =>
                {
                    if (path == "/releases/latest")
                    {
                        string tag = Volatile.Read(ref phase) == 0 ? "v1.10.16" : "v1.10.25";
                        string json = BuildReleaseJson(tag, srv.BaseUrl, zipBytes.Length, false, false, true);
                        return new LocalHttpServer.HttpResult(200, "application/json", Encoding.UTF8.GetBytes(json));
                    }
                    if (path == "/download/v1.10.25/AfuDesk-windows-x64.zip")
                    {
                        return new LocalHttpServer.HttpResult(200, "application/zip", zipBytes);
                    }
                    if (path == "/download/v1.10.25/AfuDesk-windows-x64.zip.sha256")
                    {
                        return new LocalHttpServer.HttpResult(200, "text/plain", Encoding.UTF8.GetBytes(sha + "  AfuDesk-windows-x64.zip\n"));
                    }
                    return new LocalHttpServer.HttpResult(404, "text/plain", new byte[0]);
                });

                FileStream dllLock = null;
                bool lockTaken = false;
                try
                {
                    using (srv)
                    {
                        MockProcessHost host = new MockProcessHost();
                        LauncherOptions opts = new LauncherOptions
                        {
                            SkipPayloadVersionCheck = true,
                            AppDir = appDir,
                            ApiUrl = srv.BaseUrl + "/releases/latest",
                            AllowedUrlPrefix = srv.BaseUrl + "/download/",
                            CheckIntervalMs = 150,
                            FileCopier = (s, d) =>
                            {
                                if (d.EndsWith("data.dll", StringComparison.OrdinalIgnoreCase))
                                {
                                    if (!lockTaken)
                                    {
                                        File.Copy(s, d, true);
                                        dllLock = new FileStream(d, FileMode.Open, FileAccess.Read, FileShare.None);
                                        lockTaken = true;
                                    }
                                    throw new IOException("Simulated locked DLL blocking rollback");
                                }
                                File.Copy(s, d, true);
                            }
                        };
                        LauncherService svc = new LauncherService(opts, host);
                        using (CancellationTokenSource cts = new CancellationTokenSource())
                        {
                            Thread runner = new Thread(() => svc.RunWithPeriodicChecks(cts.Token));
                            runner.IsBackground = true;
                            runner.Start();

                            DateTime deadline = DateTime.UtcNow.AddSeconds(10);
                            while (host.StartCount < 1 && DateTime.UtcNow < deadline) Thread.Sleep(20);
                            AssertTrue(host.StartCount == 1, "Initial app started");
                            Volatile.Write(ref phase, 1);

                            string logPath = Path.Combine(appDir, "launcher.log");
                            deadline = DateTime.UtcNow.AddSeconds(15);
                            while (DateTime.UtcNow < deadline)
                            {
                                if (File.Exists(logPath) && File.ReadAllText(logPath, Encoding.UTF8).Contains("[PERIODIC ERROR]"))
                                    break;
                                Thread.Sleep(25);
                            }
                            AssertTrue(File.Exists(logPath) && File.ReadAllText(logPath, Encoding.UTF8).Contains("[PERIODIC ERROR]"), "Rollback failure logged");

                            Thread.Sleep(600);
                            AssertTrue(host.StartCount == 1, "Periodic restart must stay deferred while DLL rollback is pending");

                            Volatile.Write(ref phase, 0);
                            dllLock.Dispose();
                            dllLock = null;

                            AssertTrue(host.SecondStartEvent.Wait(8000), "App must restart once pending restore finishes");
                            cts.Cancel();
                            host.ReleaseAllLocks();
                            AssertTrue(runner.Join(5000), "Runner exited cleanly");
                            AssertEquals("v1-exe", File.ReadAllText(Path.Combine(appDir, "afudesk.exe"), Encoding.UTF8), "Exe rolled back");
                            AssertEquals("v1-data", File.ReadAllText(dll, Encoding.UTF8), "DLL rolled back before restart");
                        }
                    }
                }
                finally
                {
                    if (dllLock != null) dllLock.Dispose();
                }
            }
            finally { DeleteDirSafe(appDir); }
        }

        private static void Test_ApplyDirectoryWithRollback_LauncherNeverMissingDuringSelfReplacement()
        {
            string temp = CreateTempDir();
            try
            {
                string src = Path.Combine(temp, "src");
                string target = Path.Combine(temp, "target");
                string backup = Path.Combine(temp, "backup");
                Directory.CreateDirectory(src);
                Directory.CreateDirectory(target);

                string targetLauncher = Path.Combine(target, "AfuDeskLauncher.exe");
                File.WriteAllText(Path.Combine(target, "afudesk.exe"), "v1-exe", Encoding.UTF8);
                File.WriteAllText(targetLauncher, "v1-launcher", Encoding.UTF8);

                File.WriteAllText(Path.Combine(src, "afudesk.exe"), "v2-exe", Encoding.UTF8);
                File.WriteAllText(Path.Combine(src, "AfuDeskLauncher.exe"), "v2-launcher", Encoding.UTF8);
                File.WriteAllText(Path.Combine(src, "zzz_after.bin"), "v2-after", Encoding.UTF8);

                bool alwaysPresent = true;
                UpdateApplier.ApplyDirectoryWithRollback(src, target, backup, (s, d) =>
                {
                    if (!File.Exists(targetLauncher)) alwaysPresent = false;
                    File.Copy(s, d, true);
                    if (!File.Exists(targetLauncher)) alwaysPresent = false;
                });
                AssertTrue(alwaysPresent, "AfuDeskLauncher.exe must never be absent at any point during update");
                AssertEquals("v2-launcher", File.ReadAllText(targetLauncher, Encoding.UTF8), "Launcher atomically updated");

                // Simulate crash right after atomic swap while backup + staged tmp still exist.
                string tx = Path.Combine(target, UpdateApplier.TransactionDir);
                string txBackup = Path.Combine(tx, "backup");
                Directory.CreateDirectory(txBackup);
                File.WriteAllText(Path.Combine(txBackup, "AfuDeskLauncher.exe"), "v1-launcher", Encoding.UTF8);
                File.WriteAllText(Path.Combine(tx, "launcher.tmp"), "partial-tmp", Encoding.UTF8);
                AssertTrue(UpdateApplier.CompletePendingRestore(target) == 0, "Interrupted launcher recovery completes");
                AssertEquals("v1-launcher", File.ReadAllText(targetLauncher, Encoding.UTF8), "Launcher recovered to v1");
                AssertTrue(!Directory.Exists(tx), "Transaction dir cleaned after recovery");
            }
            finally { DeleteDirSafe(temp); }
        }

        private static void Test_CrashMidUpdate_NextStartupDeletesNewlyCreatedFilesAndRestoresBackup()
        {
            string temp = CreateTempDir();
            try
            {
                string src = Path.Combine(temp, "src");
                string target = Path.Combine(temp, "target");
                string backup = Path.Combine(temp, "backup");
                string crashedSnapshot = Path.Combine(temp, "crashed");
                Directory.CreateDirectory(src);
                Directory.CreateDirectory(target);

                File.WriteAllText(Path.Combine(target, "afudesk.exe"), "v1-exe", Encoding.UTF8);
                File.WriteAllText(Path.Combine(src, "aaa_new.dll"), "v2-new-dll", Encoding.UTF8);
                Directory.CreateDirectory(Path.Combine(src, "sub"));
                File.WriteAllText(Path.Combine(src, "sub", "added.dat"), "v2-nested-new", Encoding.UTF8);
                File.WriteAllText(Path.Combine(src, "afudesk.exe"), "v2-exe", Encoding.UTF8);
                File.WriteAllText(Path.Combine(src, "zzz_fail.bin"), "v2-fail", Encoding.UTF8);

                bool markerPersistedBeforeCopy = false;
                bool snapshotTaken = false;
                try
                {
                    UpdateApplier.ApplyDirectoryWithRollback(src, target, backup, (s, d) =>
                    {
                        if (d.EndsWith("aaa_new.dll", StringComparison.OrdinalIgnoreCase))
                        {
                            markerPersistedBeforeCopy = File.Exists(
                                Path.Combine(target, UpdateApplier.TransactionDir, "created", "aaa_new.dll"));
                        }
                        if (d.EndsWith("zzz_fail.bin", StringComparison.OrdinalIgnoreCase))
                        {
                            CopyDirectoryRecursive(target, crashedSnapshot);
                            snapshotTaken = true;
                            throw new IOException("Simulated crash before zzz_fail");
                        }
                        File.Copy(s, d, true);
                    });
                }
                catch (IOException) { }

                AssertTrue(markerPersistedBeforeCopy, "Persistent created marker must exist before writing new file");
                AssertTrue(snapshotTaken, "Crashed mid-update snapshot captured");

                // On next startup after an ungraceful termination, CompletePendingRestore runs on the crashed directory.
                AssertTrue(UpdateApplier.CompletePendingRestore(crashedSnapshot) == 0, "Crash recovery completes");
                AssertEquals("v1-exe", File.ReadAllText(Path.Combine(crashedSnapshot, "afudesk.exe"), Encoding.UTF8), "Existing exe restored after crash");
                AssertTrue(!File.Exists(Path.Combine(crashedSnapshot, "aaa_new.dll")), "Newly added root file deleted on crash recovery");
                AssertTrue(!File.Exists(Path.Combine(crashedSnapshot, "sub", "added.dat")), "Newly added nested file deleted on crash recovery");
                AssertTrue(!Directory.Exists(Path.Combine(crashedSnapshot, UpdateApplier.TransactionDir)), "Transaction dir cleaned up");
            }
            finally { DeleteDirSafe(temp); }
        }

        private static void Test_RecoverDirectory_ReadOnlyFilesCompleteAndPreserveAttributes()
        {
            string temp = CreateTempDir();
            try
            {
                // 1. Identical + changed + created + launcher ReadOnly files in pending restore.
                string target = Directory.CreateDirectory(Path.Combine(temp, "target")).FullName;
                string tx = Path.Combine(target, UpdateApplier.TransactionDir);
                string backups = Directory.CreateDirectory(Path.Combine(tx, "backup")).FullName;
                string created = Directory.CreateDirectory(Path.Combine(tx, "created")).FullName;

                string sameFile = Path.Combine(target, "same.dat");
                string sameBackup = Path.Combine(backups, "same.dat");
                File.WriteAllText(sameFile, "v1-same", Encoding.UTF8);
                File.SetAttributes(sameFile, FileAttributes.ReadOnly);
                File.WriteAllText(sameBackup, "v1-same", Encoding.UTF8);
                File.SetAttributes(sameBackup, FileAttributes.ReadOnly);

                string changedFile = Path.Combine(target, "changed.dat");
                string changedBackup = Path.Combine(backups, "changed.dat");
                File.WriteAllText(changedFile, "v2-changed", Encoding.UTF8);
                File.SetAttributes(changedFile, FileAttributes.ReadOnly);
                File.WriteAllText(changedBackup, "v1-original", Encoding.UTF8);
                File.SetAttributes(changedBackup, FileAttributes.ReadOnly);

                string launcherFile = Path.Combine(target, "AfuDeskLauncher.exe");
                string launcherBackup = Path.Combine(backups, "AfuDeskLauncher.exe");
                File.WriteAllText(launcherFile, "v2-launcher", Encoding.UTF8);
                File.SetAttributes(launcherFile, FileAttributes.ReadOnly);
                File.WriteAllText(launcherBackup, "v1-launcher", Encoding.UTF8);
                File.SetAttributes(launcherBackup, FileAttributes.ReadOnly);

                string newFile = Path.Combine(target, "added.dat");
                string newMarker = Path.Combine(created, "added.dat");
                File.WriteAllText(newFile, "v2-new", Encoding.UTF8);
                File.SetAttributes(newFile, FileAttributes.ReadOnly);
                File.WriteAllText(newMarker, string.Empty, Encoding.UTF8);
                File.SetAttributes(newMarker, FileAttributes.ReadOnly);

                AssertTrue(UpdateApplier.CompletePendingRestore(target) == 0, "ReadOnly pending restore must complete without looping");
                AssertEquals("v1-same", File.ReadAllText(sameFile, Encoding.UTF8), "Identical ReadOnly target preserved");
                AssertTrue((File.GetAttributes(sameFile) & FileAttributes.ReadOnly) != 0, "Identical target keeps ReadOnly attribute");
                AssertEquals("v1-original", File.ReadAllText(changedFile, Encoding.UTF8), "Changed ReadOnly target restored");
                AssertTrue((File.GetAttributes(changedFile) & FileAttributes.ReadOnly) != 0, "Restored target preserves original ReadOnly attribute");
                AssertEquals("v1-launcher", File.ReadAllText(launcherFile, Encoding.UTF8), "ReadOnly launcher restored");
                AssertTrue((File.GetAttributes(launcherFile) & FileAttributes.ReadOnly) != 0, "Restored launcher preserves original ReadOnly attribute");
                AssertTrue(!File.Exists(newFile), "ReadOnly created file deleted on rollback");
                AssertTrue(!Directory.Exists(tx), "Transaction directory removed after ReadOnly recovery");
                AssertTrue(Directory.GetFiles(target, "AfuDeskLauncher.exe.old*").Length == 0, "Old ReadOnly launcher files cleaned up");

                // 2. Locked ReadOnly target must keep ReadOnly attribute while deferred and restore once unlocked.
                string lockedFile = Path.Combine(target, "locked.dat");
                string lockedBackup = Path.Combine(backups, "locked.dat");
                Directory.CreateDirectory(backups);
                File.WriteAllText(lockedFile, "v2-locked", Encoding.UTF8);
                File.SetAttributes(lockedFile, FileAttributes.ReadOnly);
                File.WriteAllText(lockedBackup, "v1-locked", Encoding.UTF8);
                File.SetAttributes(lockedBackup, FileAttributes.ReadOnly);
                using (new FileStream(lockedFile, FileMode.Open, FileAccess.Read, FileShare.Read))
                {
                    AssertTrue(UpdateApplier.CompletePendingRestore(target) == 1, "Locked ReadOnly file still defers restore");
                    AssertTrue((File.GetAttributes(lockedFile) & FileAttributes.ReadOnly) != 0, "Failed restore attempt must not strip ReadOnly attribute");
                }
                AssertTrue(UpdateApplier.CompletePendingRestore(target) == 0, "Unlocked ReadOnly file completes restore");
                AssertEquals("v1-locked", File.ReadAllText(lockedFile, Encoding.UTF8), "Locked ReadOnly file restored after unlock");
                AssertTrue((File.GetAttributes(lockedFile) & FileAttributes.ReadOnly) != 0, "Restored file preserves ReadOnly attribute");

                // 3. End-to-end startup update blocked by a ReadOnly installation file rolls back and still launches old app.
                string appDir = Directory.CreateDirectory(Path.Combine(temp, "app")).FullName;
                string roData = Path.Combine(appDir, "data.dat");
                File.WriteAllText(Path.Combine(appDir, "afudesk.exe"), "v1-exe", Encoding.UTF8);
                File.WriteAllText(roData, "v1-ro-data", Encoding.UTF8);
                File.SetAttributes(roData, FileAttributes.ReadOnly);
                File.WriteAllText(Path.Combine(appDir, "version.json"), "{\"version\":\"1.10.16\",\"last_check\":0}", Encoding.UTF8);

                string sha;
                byte[] zipBytes = CreatePackageZip(new Dictionary<string, string>
                {
                    { "afudesk.exe", "v2-exe" },
                    { "data.dat", "v2-ro-data" }
                }, out sha);

                LocalHttpServer srv = null;
                srv = new LocalHttpServer(path =>
                {
                    if (path == "/releases/latest")
                    {
                        string json = BuildReleaseJson("v1.10.25", srv.BaseUrl, zipBytes.Length, false, false, true);
                        return new LocalHttpServer.HttpResult(200, "application/json", Encoding.UTF8.GetBytes(json));
                    }
                    if (path == "/download/v1.10.25/AfuDesk-windows-x64.zip")
                    {
                        return new LocalHttpServer.HttpResult(200, "application/zip", zipBytes);
                    }
                    if (path == "/download/v1.10.25/AfuDesk-windows-x64.zip.sha256")
                    {
                        return new LocalHttpServer.HttpResult(200, "text/plain", Encoding.UTF8.GetBytes(sha + "  AfuDesk-windows-x64.zip\n"));
                    }
                    return new LocalHttpServer.HttpResult(404, "text/plain", new byte[0]);
                });
                using (srv)
                {
                    MockProcessHost host = new MockProcessHost();
                    LauncherOptions opts = new LauncherOptions
                    {
                        SkipPayloadVersionCheck = true,
                        AppDir = appDir,
                        ApiUrl = srv.BaseUrl + "/releases/latest",
                        AllowedUrlPrefix = srv.BaseUrl + "/download/",
                        NoWatch = true
                    };
                    new LauncherService(opts, host).RunWithPeriodicChecks();
                    host.ReleaseAllLocks();

                    AssertTrue(host.StartCount == 1, "Existing app must launch instead of hanging on ReadOnly rollback");
                    AssertEquals("v1-exe", File.ReadAllText(Path.Combine(appDir, "afudesk.exe"), Encoding.UTF8), "Exe rolled back cleanly");
                    AssertEquals("v1-ro-data", File.ReadAllText(roData, Encoding.UTF8), "ReadOnly data intact");
                    AssertTrue((File.GetAttributes(roData) & FileAttributes.ReadOnly) != 0, "ReadOnly data keeps attribute");
                    AssertTrue(Directory.GetDirectories(appDir, UpdateApplier.BackupDirPrefix + "*").Length == 0, "Owned backup dir cleaned up");
                }
            }
            finally
            {
                try { UpdateApplier.DeleteDirectoryForce(temp); }
                catch { DeleteDirSafe(temp); }
            }
        }

        private static void Test_Startup_CleansOwnedInterruptedBackupsAndPreservesForeignDirs()
        {
            string temp = CreateTempDir();
            try
            {
                string appDir = Directory.CreateDirectory(Path.Combine(temp, "app")).FullName;
                string src = Directory.CreateDirectory(Path.Combine(temp, "src")).FullName;
                File.WriteAllText(Path.Combine(appDir, "afudesk.exe"), "v1-exe", Encoding.UTF8);
                string roOld = Path.Combine(appDir, "legacy.dat");
                File.WriteAllText(roOld, "v1-legacy", Encoding.UTF8);
                File.SetAttributes(roOld, FileAttributes.ReadOnly);
                File.WriteAllText(Path.Combine(src, "afudesk.exe"), "v2-exe", Encoding.UTF8);

                // Simulate crash right after CommitPendingRestore moved .afu-restore-v2 into .afu-backup-<txId>,
                // before the finally block deleted it.
                string committedBackup = Path.Combine(appDir, UpdateApplier.BackupDirPrefix + Guid.NewGuid().ToString("N"));
                UpdateApplier.ApplyDirectoryWithRollback(src, appDir, committedBackup);
                AssertTrue(Directory.Exists(committedBackup), "Committed backup remains before post-apply cleanup");

                // Simulate crash during backup copy phase (partial .afu-backup-<txId> before .afu-restore-v2).
                string partialBackup = Path.Combine(appDir, UpdateApplier.BackupDirPrefix + Guid.NewGuid().ToString("N"));
                Directory.CreateDirectory(partialBackup);
                string partialTxId = Path.GetFileName(partialBackup).Substring(UpdateApplier.BackupDirPrefix.Length);
                File.WriteAllText(Path.Combine(partialBackup, ".afu-launcher-owner"),
                    "afudesk-launcher-tx-v1\n" + partialTxId + "\n" + Path.GetFullPath(appDir).TrimEnd('\\', '/'),
                    Encoding.UTF8);
                File.WriteAllText(Path.Combine(partialBackup, "afudesk.exe"), "stale-partial-backup", Encoding.UTF8);

                // Simulate leftover cross-volume committed directory with valid ownership marker.
                string doneDir = Path.Combine(appDir, UpdateApplier.CommittedDirPrefix + Guid.NewGuid().ToString("N"));
                Directory.CreateDirectory(doneDir);
                string doneTxId = Path.GetFileName(doneDir).Substring(UpdateApplier.CommittedDirPrefix.Length);
                File.WriteAllText(Path.Combine(doneDir, ".afu-launcher-owner"),
                    "afudesk-launcher-tx-v1\n" + doneTxId + "\n" + Path.GetFullPath(appDir).TrimEnd('\\', '/'),
                    Encoding.UTF8);
                File.WriteAllText(Path.Combine(doneDir, "old.dat"), "stale-committed", Encoding.UTF8);

                // Foreign or wrong-target directories must NEVER be removed.
                string foreignNoMarker = Directory.CreateDirectory(Path.Combine(appDir, ".afu-backup-foreign")).FullName;
                File.WriteAllText(Path.Combine(foreignNoMarker, "keep.txt"), "keep", Encoding.UTF8);
                string wrongTargetBackup = Directory.CreateDirectory(Path.Combine(appDir, UpdateApplier.BackupDirPrefix + "other1234")).FullName;
                File.WriteAllText(Path.Combine(wrongTargetBackup, ".afu-launcher-owner"),
                    "afudesk-launcher-tx-v1\nother1234\n" + Path.Combine(temp, "somewhere_else"),
                    Encoding.UTF8);
                File.WriteAllText(Path.Combine(wrongTargetBackup, "keep.txt"), "keep", Encoding.UTF8);

                // While an active pending restore is locked, owned backup dirs must stay untouched until restore finishes.
                string tx = Path.Combine(appDir, UpdateApplier.TransactionDir);
                string txBackups = Directory.CreateDirectory(Path.Combine(tx, "backup")).FullName;
                File.WriteAllText(Path.Combine(txBackups, "legacy.dat"), "v1-legacy-pending", Encoding.UTF8);
                using (new FileStream(roOld, FileMode.Open, FileAccess.Read, FileShare.None))
                {
                    AssertTrue(UpdateApplier.CompletePendingRestore(appDir) == 1, "Active pending restore is deferred while locked");
                    AssertTrue(Directory.Exists(committedBackup), "Owned backup preserved while pending restore is incomplete");
                }

                // Startup under update lock completes pending restore and cleans up all verified owned backups.
                using (var srv = new LocalHttpServer(_ => new LocalHttpServer.HttpResult(500, "text/plain", new byte[0])))
                {
                    MockProcessHost host = new MockProcessHost();
                    LauncherOptions opts = new LauncherOptions
                    {
                        AppDir = appDir,
                        ApiUrl = srv.BaseUrl + "/releases/latest",
                        SkipStartupCheck = true,
                        NoWatch = true
                    };
                    new LauncherService(opts, host).RunWithPeriodicChecks();
                    host.ReleaseAllLocks();

                    AssertTrue(host.StartCount == 1, "App launches after recovery and backup cleanup");
                    AssertTrue(!Directory.Exists(committedBackup), "Committed backup removed on startup");
                    AssertTrue(!Directory.Exists(partialBackup), "Partial backup removed on startup");
                    AssertTrue(!Directory.Exists(doneDir), "Cross-volume committed backup removed on startup");
                    AssertTrue(Directory.Exists(foreignNoMarker), "Unowned .afu-backup-* without marker preserved");
                    AssertTrue(Directory.Exists(wrongTargetBackup), "Backup owned by another target dir preserved");
                }
            }
            finally
            {
                try { UpdateApplier.DeleteDirectoryForce(temp); }
                catch { DeleteDirSafe(temp); }
            }
        }
        public static int Main(string[] args)
        {
            var tests = new List<KeyValuePair<string, Action>>
            {
                new KeyValuePair<string, Action>("ParseLatestRelease_GitHubNestedUploader_FindsZipAndSha", Test_ParseLatestRelease_GitHubNestedUploader_FindsZipAndSha),
                new KeyValuePair<string, Action>("ParseLatestRelease_RejectsDraftPrereleaseMissingShaUntrustedUrlAndOlder", Test_ParseLatestRelease_RejectsDraftPrereleaseMissingShaUntrustedUrlAndOlder),
                new KeyValuePair<string, Action>("ParseLatestRelease_RejectsUserinfoAndPathTraversalUrls", Test_ParseLatestRelease_RejectsUserinfoAndPathTraversalUrls),
                new KeyValuePair<string, Action>("VersionComparer_NumericSemverAndPrereleaseRejection", Test_VersionComparer_NumericSemverAndPrereleaseRejection),
                new KeyValuePair<string, Action>("ParseOptions_Defaults30MinAndParsesOverrides", Test_ParseOptions_Defaults30MinAndParsesOverrides),
                new KeyValuePair<string, Action>("StartupUpdate_IgnoresRecentLastCheckAndUpdatesFiles", Test_StartupUpdate_IgnoresRecentLastCheckAndUpdatesFiles),
                new KeyValuePair<string, Action>("StartupUpdate_SupportsNestedAfuDeskZipLayout", Test_StartupUpdate_SupportsNestedAfuDeskZipLayout),
                new KeyValuePair<string, Action>("Update_RejectsSha256MismatchAndLeavesExistingAppIntact", Test_Update_RejectsSha256MismatchAndLeavesExistingAppIntact),
                new KeyValuePair<string, Action>("ApplyDirectoryWithRollback_RestoresBackupOnPartialFailure", Test_ApplyDirectoryWithRollback_RestoresBackupOnPartialFailure),
                new KeyValuePair<string, Action>("ApplyDirectoryWithRollback_RestoresLockedLauncherOnPartialFailure", Test_ApplyDirectoryWithRollback_RestoresLockedLauncherOnPartialFailure),
                new KeyValuePair<string, Action>("ApplyDirectoryWithRollback_KeepsBackupWhenRestoreFails", Test_ApplyDirectoryWithRollback_KeepsBackupWhenRestoreFails),
                new KeyValuePair<string, Action>("ForwardedArgumentsRoundTrip", Test_ForwardedArgumentsRoundTrip),
                new KeyValuePair<string, Action>("PendingRestoreBlocksCheckUntilUnlocked", Test_PendingRestoreBlocksCheckUntilUnlocked),
                new KeyValuePair<string, Action>("BackupFailureLeavesInstallationUntouched", Test_BackupFailureLeavesInstallationUntouched),
                new KeyValuePair<string, Action>("VerifyPayloadVersion_RejectsMismatchAndUnreadable", Test_VerifyPayloadVersion_RejectsMismatchAndUnreadable),
                new KeyValuePair<string, Action>("StopRunningFails_UpdateIsPostponed", Test_StopRunningFails_UpdateIsPostponed),
                new KeyValuePair<string, Action>("PeriodicCheck_WhileAppRunning_DownloadsStopsReplacesAndRestarts", Test_PeriodicCheck_WhileAppRunning_DownloadsStopsReplacesAndRestarts),
                new KeyValuePair<string, Action>("PeriodicCheck_RollbackAfterStop_RestartsOldApp", Test_PeriodicCheck_RollbackAfterStop_RestartsOldApp),
                new KeyValuePair<string, Action>("PeriodicCheck_StartAppThrowsOnceAfterUpdate_RecoversWithoutObjectDisposed", Test_PeriodicCheck_StartAppThrowsOnceAfterUpdate_RecoversWithoutObjectDisposed),
                new KeyValuePair<string, Action>("OfflineOrHttp500_StillLaunchesExistingApp", Test_OfflineOrHttp500_StillLaunchesExistingApp),
                new KeyValuePair<string, Action>("ConsecutiveUpdates_WhileLauncherOldLocked_Succeeds", Test_ConsecutiveUpdates_WhileLauncherOldLocked_Succeeds),
                new KeyValuePair<string, Action>("SkipStartupCheck_CleansOldLauncherAndLaunchesWithoutApiCall", Test_SkipStartupCheck_CleansOldLauncherAndLaunchesWithoutApiCall),
                new KeyValuePair<string, Action>("RunCheckOnce_ReturnsNonZeroOnErrorAndZeroOnSuccess", Test_RunCheckOnce_ReturnsNonZeroOnErrorAndZeroOnSuccess),
                new KeyValuePair<string, Action>("Startup_DefersLaunchUntilPendingRestoreCompletes", Test_Startup_DefersLaunchUntilPendingRestoreCompletes),
                new KeyValuePair<string, Action>("PeriodicCheck_DefersRestartUntilPendingRestoreCompletes", Test_PeriodicCheck_DefersRestartUntilPendingRestoreCompletes),
                new KeyValuePair<string, Action>("ApplyDirectoryWithRollback_LauncherNeverMissingDuringSelfReplacement", Test_ApplyDirectoryWithRollback_LauncherNeverMissingDuringSelfReplacement),
                new KeyValuePair<string, Action>("CrashMidUpdate_NextStartupDeletesNewlyCreatedFilesAndRestoresBackup", Test_CrashMidUpdate_NextStartupDeletesNewlyCreatedFilesAndRestoresBackup),
                new KeyValuePair<string, Action>("RecoverDirectory_ReadOnlyFilesCompleteAndPreserveAttributes", Test_RecoverDirectory_ReadOnlyFilesCompleteAndPreserveAttributes),
                new KeyValuePair<string, Action>("Startup_CleansOwnedInterruptedBackupsAndPreservesForeignDirs", Test_Startup_CleansOwnedInterruptedBackupsAndPreservesForeignDirs)
            };
            int passed = 0;
            int failed = 0;
            foreach (KeyValuePair<string, Action> t in tests)
            {
                try
                {
                    t.Value();
                    Console.WriteLine("PASS: " + t.Key);
                    passed++;
                }
                catch (Exception ex)
                {
                    Console.Error.WriteLine("FAIL: " + t.Key + " -> " + ex.Message);
                    failed++;
                }
            }

            Console.WriteLine(string.Format("SUMMARY: {0} passed, {1} failed, {2} total", passed, failed, tests.Count));
            return failed == 0 ? 0 : 1;
        }
    }
}
