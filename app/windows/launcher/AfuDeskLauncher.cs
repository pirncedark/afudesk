using System;
using System.Collections;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Net;
using System.Net.Cache;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Web.Script.Serialization;

namespace AfuDeskLauncher
{
    public static class VersionComparer
    {
        private static readonly Regex SemverRegex = new Regex(
            @"^v?(\d+)\.(\d+)\.(\d+)(?:\+\d+)?$",
            RegexOptions.Compiled);

        public static bool TryParse(string raw, out int major, out int minor, out int patch)
        {
            major = 0;
            minor = 0;
            patch = 0;
            if (string.IsNullOrWhiteSpace(raw))
            {
                return false;
            }
            Match m = SemverRegex.Match(raw.Trim());
            if (!m.Success)
            {
                return false;
            }
            return int.TryParse(m.Groups[1].Value, out major)
                && int.TryParse(m.Groups[2].Value, out minor)
                && int.TryParse(m.Groups[3].Value, out patch);
        }

        public static string Normalize(string raw)
        {
            int major, minor, patch;
            if (!TryParse(raw, out major, out minor, out patch))
            {
                return null;
            }
            return string.Format("{0}.{1}.{2}", major, minor, patch);
        }

        public static bool IsNewer(string remote, string local)
        {
            int rMaj, rMin, rPat;
            int lMaj, lMin, lPat;
            if (!TryParse(remote, out rMaj, out rMin, out rPat))
            {
                return false;
            }
            if (!TryParse(local, out lMaj, out lMin, out lPat))
            {
                return false;
            }
            if (rMaj != lMaj) return rMaj > lMaj;
            if (rMin != lMin) return rMin > lMin;
            return rPat > lPat;
        }
    }

    public sealed class ReleaseInfo
    {
        public string TagName { get; private set; }
        public string Version { get; private set; }
        public string ZipUrl { get; private set; }
        public string ShaUrl { get; private set; }
        public long ZipSize { get; private set; }

        public ReleaseInfo(string tagName, string version, string zipUrl, string shaUrl, long zipSize)
        {
            TagName = tagName;
            Version = version;
            ZipUrl = zipUrl;
            ShaUrl = shaUrl;
            ZipSize = zipSize;
        }
    }

    public static class ReleaseParser
    {
        public const string DefaultAssetName = "AfuDesk-windows-x64.zip";
        public const string DefaultAllowedUrlPrefix = "https://github.com/pirncedark/afudesk/releases/download/";
        private const long MaxPackageBytes = 1024L * 1024L * 1024L;

        public static ReleaseInfo ParseLatestRelease(
            string json,
            string currentVersion,
            string assetName = DefaultAssetName,
            string allowedUrlPrefix = DefaultAllowedUrlPrefix)
        {
            if (string.IsNullOrWhiteSpace(json))
            {
                return null;
            }

            JavaScriptSerializer serializer = new JavaScriptSerializer();
            serializer.MaxJsonLength = int.MaxValue;
            Dictionary<string, object> root = serializer.DeserializeObject(json) as Dictionary<string, object>;
            if (root == null)
            {
                return null;
            }

            object draftObj;
            object prereleaseObj;
            if (!root.TryGetValue("draft", out draftObj) || !(draftObj is bool) || (bool)draftObj)
            {
                return null;
            }
            if (!root.TryGetValue("prerelease", out prereleaseObj) || !(prereleaseObj is bool) || (bool)prereleaseObj)
            {
                return null;
            }

            string tagName = GetString(root, "tag_name");
            string normalizedVersion = VersionComparer.Normalize(tagName);
            if (normalizedVersion == null || !VersionComparer.IsNewer(tagName, currentVersion))
            {
                return null;
            }

            object assetsObj;
            if (!root.TryGetValue("assets", out assetsObj))
            {
                return null;
            }
            IEnumerable assets = assetsObj as IEnumerable;
            if (assets == null)
            {
                return null;
            }

            Dictionary<string, object> zipAsset = null;
            Dictionary<string, object> shaAsset = null;
            string shaAssetName = assetName + ".sha256";

            foreach (object item in assets)
            {
                Dictionary<string, object> asset = item as Dictionary<string, object>;
                if (asset == null) continue;
                string name = GetString(asset, "name");
                if (string.Equals(name, assetName, StringComparison.Ordinal))
                {
                    zipAsset = asset;
                }
                else if (string.Equals(name, shaAssetName, StringComparison.Ordinal))
                {
                    shaAsset = asset;
                }
            }

            if (zipAsset == null || shaAsset == null)
            {
                return null;
            }

            string zipUrl = GetString(zipAsset, "browser_download_url");
            string shaUrl = GetString(shaAsset, "browser_download_url");
            if (!IsAllowedDownloadUrl(zipUrl, allowedUrlPrefix) || !IsAllowedDownloadUrl(shaUrl, allowedUrlPrefix))
            {
                throw new InvalidDataException("Yayin adresi gecersiz");
            }

            long zipSize = GetInt64(zipAsset, "size");
            if (zipSize <= 0 || zipSize > MaxPackageBytes)
            {
                return null;
            }

            return new ReleaseInfo(tagName, normalizedVersion, zipUrl, shaUrl, zipSize);
        }

        private static bool IsAllowedDownloadUrl(string url, string allowedUrlPrefix)
        {
            if (string.IsNullOrWhiteSpace(url) || string.IsNullOrWhiteSpace(allowedUrlPrefix))
            {
                return false;
            }
            Uri uri;
            Uri prefixUri;
            if (!Uri.TryCreate(url, UriKind.Absolute, out uri) ||
                !Uri.TryCreate(allowedUrlPrefix, UriKind.Absolute, out prefixUri))
            {
                return false;
            }
            if (!string.Equals(uri.Scheme, prefixUri.Scheme, StringComparison.OrdinalIgnoreCase) ||
                !string.Equals(uri.Host, prefixUri.Host, StringComparison.OrdinalIgnoreCase) ||
                uri.Port != prefixUri.Port ||
                !string.IsNullOrEmpty(uri.UserInfo))
            {
                return false;
            }
            return uri.AbsolutePath.StartsWith(prefixUri.AbsolutePath, StringComparison.OrdinalIgnoreCase);
        }

        private static string GetString(Dictionary<string, object> dict, string key)
        {
            object val;
            return dict.TryGetValue(key, out val) ? val as string : null;
        }

        private static long GetInt64(Dictionary<string, object> dict, string key)
        {
            object val;
            if (!dict.TryGetValue(key, out val) || val == null)
            {
                return -1;
            }
            try
            {
                return Convert.ToInt64(val);
            }
            catch
            {
                return -1;
            }
        }
    }

    public static class UpdateApplier
    {
        private static readonly Regex Sha256Regex = new Regex("^[a-fA-F0-9]{64}$", RegexOptions.Compiled);

        public static string ResolvePayloadRoot(string stageDir)
        {
            if (File.Exists(Path.Combine(stageDir, "afudesk.exe")))
            {
                return stageDir;
            }
            string nested = Path.Combine(stageDir, "AfuDesk");
            if (File.Exists(Path.Combine(nested, "afudesk.exe")))
            {
                return nested;
            }
            throw new InvalidDataException("Paket eksik: afudesk.exe bulunamadi");
        }

        public static string ReadExeVersion(string exePath)
        {
            try
            {
                FileVersionInfo info = FileVersionInfo.GetVersionInfo(exePath);
                string normalized = VersionComparer.Normalize(info.ProductVersion)
                    ?? VersionComparer.Normalize(info.FileVersion);
                if (normalized == null &&
                    (info.FileMajorPart > 0 || info.FileMinorPart > 0 || info.FileBuildPart > 0))
                {
                    normalized = string.Format("{0}.{1}.{2}",
                        info.FileMajorPart, info.FileMinorPart, info.FileBuildPart);
                }
                return normalized;
            }
            catch
            {
                return null;
            }
        }

        // Paketteki afudesk.exe surumu etiketle ayni degilse kurulum yapilmaz;
        // eski exe'li paket sonsuz guncelle-yeniden baslat dongusu uretebilir.
        public static void VerifyPayloadVersion(string payloadRoot, string expectedVersion, Func<string, string> reader = null)
        {
            string exe = Path.Combine(payloadRoot, "afudesk.exe");
            string actual = (reader ?? ReadExeVersion)(exe);
            string expected = VersionComparer.Normalize(expectedVersion);
            if (expected == null || actual == null || !string.Equals(actual, expected, StringComparison.Ordinal))
            {
                throw new InvalidDataException(string.Format(
                    "Paket exe surumu etiketle uyusmuyor: beklenen {0}, paketteki {1}",
                    expectedVersion,
                    actual ?? "okunamadi"));
            }
        }

        public static string ParseSha256(string content)
        {
            if (string.IsNullOrWhiteSpace(content))
            {
                throw new InvalidDataException("SHA-256 ozeti bos");
            }
            string[] tokens = content.Trim().Split(new[] { ' ', '\t', '\r', '\n' }, StringSplitOptions.RemoveEmptyEntries);
            if (tokens.Length == 0 || !Sha256Regex.IsMatch(tokens[0]))
            {
                throw new InvalidDataException("SHA-256 ozeti gecersiz");
            }
            return tokens[0].ToLowerInvariant();
        }

        public static string ComputeFileSha256(string filePath)
        {
            using (SHA256 sha = SHA256.Create())
            using (FileStream fs = File.OpenRead(filePath))
            {
                byte[] hash = sha.ComputeHash(fs);
                return BitConverter.ToString(hash).Replace("-", string.Empty).ToLowerInvariant();
            }
        }

        public static void ApplyDirectoryWithRollback(
            string sourceDir,
            string targetDir,
            string backupDir,
            Action<string, string> copyFile = null)
        {
            if (!File.Exists(Path.Combine(sourceDir, "afudesk.exe")))
            {
                throw new InvalidDataException("Paket eksik: afudesk.exe bulunamadi");
            }
            Directory.CreateDirectory(targetDir);
            Directory.CreateDirectory(backupDir);

            Action<string, string> doCopy = copyFile ?? ((src, dst) => File.Copy(src, dst, true));
            string[] files = Directory.GetFiles(sourceDir, "*", SearchOption.AllDirectories);
            string pendingRoot = Path.Combine(targetDir, TransactionDir);
            string backups = Path.Combine(pendingRoot, "backup");
            string created = Path.Combine(pendingRoot, "created");
            if (CompletePendingRestore(targetDir) != 0)
            {
                throw new IOException("Onceki guncellemenin geri yuklenmesi bekleniyor");
            }

            string txId = ExtractTxId(backupDir, BackupDirPrefix) ?? Guid.NewGuid().ToString("N");
            WriteOwnershipMarker(backupDir, targetDir, txId);

            // Finish every backup before touching the installation. Incomplete
            // copies remain in the private staging directory, never in pending.
            foreach (string srcFile in files)
            {
                string rel = GetRelativePath(sourceDir, srcFile);
                string top = rel.Split(Path.DirectorySeparatorChar)[0];
                if (top.Equals(PendingRestoreDirName, StringComparison.OrdinalIgnoreCase)
                    || top.Equals(TransactionDir, StringComparison.OrdinalIgnoreCase)
                    || top.StartsWith(BackupDirPrefix, StringComparison.OrdinalIgnoreCase)
                    || top.StartsWith(CommittedDirPrefix, StringComparison.OrdinalIgnoreCase)
                    || top.Equals(OwnershipMarkerName, StringComparison.OrdinalIgnoreCase))
                    throw new InvalidDataException("Paket geri yukleme dizinini iceriyor");
                string dstFile = Path.Combine(targetDir, rel);
                if (!File.Exists(dstFile)) continue;
                string backupFile = Path.Combine(backupDir, rel);
                Directory.CreateDirectory(Path.GetDirectoryName(backupFile));
                File.Copy(dstFile, backupFile, true);
            }

            try
            {
                foreach (string srcFile in files)
                {
                    string rel = GetRelativePath(sourceDir, srcFile);
                    string dstFile = Path.Combine(targetDir, rel);
                    Directory.CreateDirectory(Path.GetDirectoryName(dstFile));
                    bool existed = File.Exists(dstFile);

                    // Publish the complete backup before the first destructive
                    // operation. A locked target or full disk during rollback
                    // can then leave the backup in its known recovery location.
                    if (existed)
                    {
                        string pending = Path.Combine(backups, rel);
                        Directory.CreateDirectory(Path.GetDirectoryName(pending));
                        File.Move(Path.Combine(backupDir, rel), pending);
                    }

                    else
                    {
                        string marker = Path.Combine(created, rel);
                        Directory.CreateDirectory(Path.GetDirectoryName(marker));
                        using (FileStream record = File.Create(marker)) { record.Flush(true); }
                    }

                    if (existed && string.Equals(rel, "AfuDeskLauncher.exe", StringComparison.OrdinalIgnoreCase))
                    {
                        CleanupOldLaunchers(targetDir);
                        string stage = Path.Combine(pendingRoot, "launcher.tmp");
                        CopyWithRetry(srcFile, stage, doCopy);
                        FileAttributes attrs = File.GetAttributes(stage);
                        if ((attrs & FileAttributes.ReadOnly) != 0)
                            File.SetAttributes(stage, attrs & ~FileAttributes.ReadOnly);
                        using (var staged = File.Open(stage, FileMode.Open, FileAccess.Write, FileShare.None)) { staged.Flush(true); }
                        File.Replace(stage, dstFile, OldLauncherPath(dstFile));
                    }
                    else
                    {
                        CopyWithRetry(srcFile, dstFile, doCopy);
                    }
                }
                // Commit all replacements with one same-volume directory rename.
                if (Directory.Exists(pendingRoot))
                    CommitPendingRestore(pendingRoot, backupDir, targetDir, txId);
            }
            catch (Exception applyError)
            {
                int remaining = CompletePendingRestore(targetDir);
                if (remaining > 0)
                    throw new IOException("Geri yukleme bekliyor: " + pendingRoot, applyError);
                throw;
            }
        }

        public const string PendingRestoreDirName = ".afu-restore";

        public const string TransactionDir = ".afu-restore-v2";

        public const string BackupDirPrefix = ".afu-backup-";

        public const string CommittedDirPrefix = TransactionDir + ".done-";

        private const string OwnershipMarkerName = ".afu-launcher-owner";

        private const string OwnershipMagic = "afudesk-launcher-tx-v1";

        private static string OldLauncherPath(string path)
        {
            string old = path + ".old";
            return File.Exists(old) ? old + "." + Guid.NewGuid().ToString("N") : old;
        }

        private static string NormalizeDir(string path)
        {
            return Path.GetFullPath(path).TrimEnd('\\', '/');
        }

        private static string ExtractTxId(string dirPath, string prefix)
        {
            string name = Path.GetFileName(NormalizeDir(dirPath));
            if (string.IsNullOrEmpty(name) || !name.StartsWith(prefix, StringComparison.OrdinalIgnoreCase))
            {
                return null;
            }
            string suffix = name.Substring(prefix.Length);
            if (string.IsNullOrEmpty(suffix) || suffix.IndexOfAny(new[] { '\\', '/', '\r', '\n' }) >= 0)
            {
                return null;
            }
            return suffix;
        }

        private static void WriteOwnershipMarker(string dir, string targetDir, string txId)
        {
            string markerPath = Path.Combine(dir, OwnershipMarkerName);
            string content = string.Join("\n", new[] { OwnershipMagic, txId, NormalizeDir(targetDir) });
            byte[] bytes = Encoding.UTF8.GetBytes(content);
            using (FileStream fs = new FileStream(markerPath, FileMode.Create, FileAccess.Write, FileShare.None))
            {
                fs.Write(bytes, 0, bytes.Length);
                fs.Flush(true);
            }
        }

        private static bool IsOwnedBackupDirectory(string dir, string targetDir, string expectedPrefix)
        {
            if ((File.GetAttributes(dir) & FileAttributes.ReparsePoint) != 0)
            {
                return false;
            }
            string expectedTxId = ExtractTxId(dir, expectedPrefix);
            if (string.IsNullOrEmpty(expectedTxId))
            {
                return false;
            }
            string markerPath = Path.Combine(dir, OwnershipMarkerName);
            if (!File.Exists(markerPath))
            {
                return false;
            }
            try
            {
                string[] lines = File.ReadAllLines(markerPath, Encoding.UTF8);
                if (lines.Length != 3)
                {
                    return false;
                }
                if (!string.Equals(lines[0].Trim(), OwnershipMagic, StringComparison.Ordinal))
                {
                    return false;
                }
                if (!string.Equals(lines[1].Trim(), expectedTxId, StringComparison.OrdinalIgnoreCase))
                {
                    return false;
                }
                return string.Equals(lines[2].Trim(), NormalizeDir(targetDir), StringComparison.OrdinalIgnoreCase);
            }
            catch
            {
                return false;
            }
        }

        public static void CleanupOwnedBackups(string targetDir)
        {
            if (string.IsNullOrEmpty(targetDir) || !Directory.Exists(targetDir)) return;
            if (Directory.Exists(Path.Combine(targetDir, PendingRestoreDirName))
                || Directory.Exists(Path.Combine(targetDir, TransactionDir)))
            {
                return;
            }
            string[] dirs;
            try
            {
                dirs = Directory.GetDirectories(targetDir);
            }
            catch
            {
                return;
            }
            foreach (string dir in dirs)
            {
                string name = Path.GetFileName(NormalizeDir(dir));
                string prefix = null;
                if (name.StartsWith(BackupDirPrefix, StringComparison.OrdinalIgnoreCase))
                {
                    prefix = BackupDirPrefix;
                }
                else if (name.StartsWith(CommittedDirPrefix, StringComparison.OrdinalIgnoreCase))
                {
                    prefix = CommittedDirPrefix;
                }
                if (prefix == null) continue;
                if (!IsOwnedBackupDirectory(dir, targetDir, prefix)) continue;
                try
                {
                    DeleteDirectoryForce(dir);
                }
                catch (IOException) { }
                catch (UnauthorizedAccessException) { }
            }
        }

        public static int CompletePendingRestore(string targetDir)
        {
            string legacy = Path.Combine(targetDir, PendingRestoreDirName);
            string transaction = Path.Combine(targetDir, TransactionDir);
            int left = RecoverDirectory(targetDir, legacy, legacy, null);
            if (left != 0) return left;
            left = RecoverDirectory(targetDir, transaction, Path.Combine(transaction, "backup"),
                Path.Combine(transaction, "created"));
            if (left == 0)
            {
                CleanupOwnedBackups(targetDir);
            }
            return left;
        }

        private static bool FilesHaveSameContent(string firstPath, string secondPath)
        {
            FileInfo firstInfo = new FileInfo(firstPath);
            FileInfo secondInfo = new FileInfo(secondPath);
            if (firstInfo.Length != secondInfo.Length)
            {
                return false;
            }
            return string.Equals(
                ComputeFileSha256(firstPath),
                ComputeFileSha256(secondPath),
                StringComparison.OrdinalIgnoreCase);
        }

        private static void DeleteFileAllowReadOnly(string path)
        {
            if (!File.Exists(path)) return;
            FileAttributes attrs = File.GetAttributes(path);
            bool hadReadOnly = (attrs & FileAttributes.ReadOnly) != 0;
            if (hadReadOnly)
            {
                File.SetAttributes(path, attrs & ~FileAttributes.ReadOnly);
            }
            try
            {
                File.Delete(path);
            }
            catch
            {
                if (hadReadOnly && File.Exists(path))
                {
                    try { File.SetAttributes(path, attrs); }
                    catch { }
                }
                throw;
            }
        }

        public static void DeleteDirectoryForce(string dir)
        {
            if (!Directory.Exists(dir)) return;
            ClearReadOnlyRecursive(dir);
            Directory.Delete(dir, true);
        }

        private static void ClearReadOnlyRecursive(string dir)
        {
            foreach (string file in Directory.GetFiles(dir))
            {
                FileAttributes attrs = File.GetAttributes(file);
                if ((attrs & FileAttributes.ReadOnly) != 0)
                {
                    File.SetAttributes(file, attrs & ~FileAttributes.ReadOnly);
                }
            }
            foreach (string sub in Directory.GetDirectories(dir))
            {
                FileAttributes attrs = File.GetAttributes(sub);
                if ((attrs & FileAttributes.ReparsePoint) != 0) continue;
                ClearReadOnlyRecursive(sub);
                if ((attrs & FileAttributes.ReadOnly) != 0)
                {
                    File.SetAttributes(sub, attrs & ~FileAttributes.ReadOnly);
                }
            }
            FileAttributes dirAttrs = File.GetAttributes(dir);
            if ((dirAttrs & FileAttributes.ReadOnly) != 0)
            {
                File.SetAttributes(dir, dirAttrs & ~FileAttributes.ReadOnly);
            }
        }

        private static void RestorePendingFile(string target, string rel, string pending, string dst)
        {
            FileAttributes pendingAttrs = File.GetAttributes(pending);
            bool pendingReadOnly = (pendingAttrs & FileAttributes.ReadOnly) != 0;
            bool dstExisted = File.Exists(dst);

            if (dstExisted && FilesHaveSameContent(pending, dst))
            {
                FileAttributes dstAttrs = File.GetAttributes(dst);
                bool dstReadOnly = (dstAttrs & FileAttributes.ReadOnly) != 0;
                if (pendingReadOnly && !dstReadOnly)
                {
                    File.SetAttributes(dst, dstAttrs | FileAttributes.ReadOnly);
                }
                else if (!pendingReadOnly && dstReadOnly)
                {
                    File.SetAttributes(dst, dstAttrs & ~FileAttributes.ReadOnly);
                }
                DeleteFileAllowReadOnly(pending);
                return;
            }

            FileAttributes dstOrigAttrs = FileAttributes.Normal;
            bool dstClearedReadOnly = false;
            if (dstExisted)
            {
                dstOrigAttrs = File.GetAttributes(dst);
                if ((dstOrigAttrs & FileAttributes.ReadOnly) != 0)
                {
                    File.SetAttributes(dst, dstOrigAttrs & ~FileAttributes.ReadOnly);
                    dstClearedReadOnly = true;
                }
            }

            bool pendingClearedReadOnly = false;
            bool restored = false;
            try
            {
                if (rel.Equals("AfuDeskLauncher.exe", StringComparison.OrdinalIgnoreCase) && dstExisted)
                {
                    if (pendingReadOnly)
                    {
                        File.SetAttributes(pending, pendingAttrs & ~FileAttributes.ReadOnly);
                        pendingClearedReadOnly = true;
                    }
                    File.Replace(pending, dst, OldLauncherPath(dst));
                    CleanupOldLaunchers(target);
                    restored = true;
                }
                else
                {
                    File.Copy(pending, dst, true);
                    restored = true;
                }

                FileAttributes restoredAttrs = File.GetAttributes(dst);
                if (pendingReadOnly && (restoredAttrs & FileAttributes.ReadOnly) == 0)
                {
                    File.SetAttributes(dst, restoredAttrs | FileAttributes.ReadOnly);
                }
                else if (!pendingReadOnly && (restoredAttrs & FileAttributes.ReadOnly) != 0)
                {
                    File.SetAttributes(dst, restoredAttrs & ~FileAttributes.ReadOnly);
                }
            }
            finally
            {
                if (!restored && dstClearedReadOnly && File.Exists(dst))
                {
                    try { File.SetAttributes(dst, dstOrigAttrs); }
                    catch { }
                }
                if (!restored && pendingClearedReadOnly && File.Exists(pending))
                {
                    try { File.SetAttributes(pending, pendingAttrs); }
                    catch { }
                }
            }

            if (restored && File.Exists(pending))
            {
                DeleteFileAllowReadOnly(pending);
            }
        }

        private static int RecoverDirectory(string target, string root, string backups, string created)
        {
            if (!Directory.Exists(root)) return 0;
            try
            {
                int remaining = 0;
                if (created != null && Directory.Exists(created))
                {
                    foreach (string marker in Directory.GetFiles(created, "*", SearchOption.AllDirectories))
                    {
                        try
                        {
                            string createdTarget = Path.Combine(target, GetRelativePath(created, marker));
                            if (File.Exists(createdTarget)) DeleteFileAllowReadOnly(createdTarget);
                            DeleteFileAllowReadOnly(marker);
                        }
                        catch (IOException) { remaining++; }
                        catch (UnauthorizedAccessException) { remaining++; }
                    }
                }
                if (Directory.Exists(backups))
                {
                    foreach (string pending in Directory.GetFiles(backups, "*", SearchOption.AllDirectories))
                    {
                        try
                        {
                            string rel = GetRelativePath(backups, pending);
                            string dst = Path.Combine(target, rel);
                            Directory.CreateDirectory(Path.GetDirectoryName(dst));
                            RestorePendingFile(target, rel, pending, dst);
                        }
                        catch (IOException) { remaining++; }
                        catch (UnauthorizedAccessException) { remaining++; }
                    }
                }
                if (remaining == 0) DeleteDirectoryForce(root);
                return remaining;
            }
            catch (IOException) { return 1; }
            catch (UnauthorizedAccessException) { return 1; }
        }

        private static void CommitPendingRestore(string pendingRoot, string backupDir, string targetDir, string txId)
        {
            string pendingDrive = Path.GetPathRoot(Path.GetFullPath(pendingRoot));
            string backupDrive = Path.GetPathRoot(Path.GetFullPath(backupDir));
            bool sameVolume = string.Equals(pendingDrive, backupDrive, StringComparison.OrdinalIgnoreCase);
            const int maxAttempts = 10;
            for (int attempt = 1; attempt <= maxAttempts; attempt++)
            {
                try
                {
                    if (!Directory.Exists(pendingRoot)) return;
                    if (sameVolume)
                    {
                        Directory.Move(pendingRoot, Path.Combine(backupDir, Guid.NewGuid().ToString("N")));
                    }
                    else
                    {
                        string commitId = string.IsNullOrEmpty(txId) ? Guid.NewGuid().ToString("N") : txId;
                        WriteOwnershipMarker(pendingRoot, targetDir, commitId);
                        string committed = Path.Combine(targetDir, CommittedDirPrefix + commitId);
                        if (Directory.Exists(committed))
                        {
                            commitId = Guid.NewGuid().ToString("N");
                            WriteOwnershipMarker(pendingRoot, targetDir, commitId);
                            committed = Path.Combine(targetDir, CommittedDirPrefix + commitId);
                        }
                        Directory.Move(pendingRoot, committed);
                        try { DeleteDirectoryForce(committed); } catch (IOException) { } catch (UnauthorizedAccessException) { }
                    }
                    return;
                }
                catch (IOException)
                {
                    if (attempt == maxAttempts) throw;
                }
                catch (UnauthorizedAccessException)
                {
                    if (attempt == maxAttempts) throw;
                }
                Thread.Sleep(150);
            }
        }
        private static void CopyWithRetry(string src, string dst, Action<string, string> copyAction)
        {
            const int maxAttempts = 10;
            for (int attempt = 1; attempt <= maxAttempts; attempt++)
            {
                try
                {
                    copyAction(src, dst);
                    return;
                }
                catch (IOException)
                {
                    if (attempt == maxAttempts) throw;
                }
                catch (UnauthorizedAccessException)
                {
                    if (attempt == maxAttempts) throw;
                }
                Thread.Sleep(200);
            }
        }

        private static string GetRelativePath(string rootDir, string fullPath)
        {
            string normalizedRoot = Path.GetFullPath(rootDir).TrimEnd('\\', '/');
            string normalizedFull = Path.GetFullPath(fullPath);
            return normalizedFull.Substring(normalizedRoot.Length + 1);
        }

        public static void TryDeleteFile(string path)
        {
            try
            {
                DeleteFileAllowReadOnly(path);
            }
            catch { }
        }
        public static void CleanupOldLaunchers(string appDir)
        {
            string[] oldFiles;
            try
            {
                oldFiles = Directory.GetFiles(appDir, "AfuDeskLauncher.exe.old*");
            }
            catch
            {
                return;
            }
            foreach (string oldFile in oldFiles)
            {
                TryDeleteFile(oldFile);
            }
        }
    }

    public interface IAppProcessHandle : IDisposable
    {
        int Id { get; }
        bool WaitForExit(int timeoutMs);
    }

    public interface IProcessHost
    {
        IAppProcessHandle StartApp(string exePath, string workingDir, string arguments);
        IAppProcessHandle FindRunningApp(string exePath);
        bool StopRunningApps(string exePath);
    }

    internal sealed class RealProcessHandle : IAppProcessHandle
    {
        private readonly Process _process;

        public RealProcessHandle(Process process)
        {
            _process = process;
        }

        public int Id { get { return _process.Id; } }

        public bool WaitForExit(int timeoutMs)
        {
            return _process.WaitForExit(timeoutMs);
        }

        public void Dispose()
        {
            _process.Dispose();
        }
    }

    public sealed class WindowsProcessHost : IProcessHost
    {
        private const uint PROCESS_QUERY_LIMITED_INFORMATION = 0x1000;

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern IntPtr OpenProcess(uint dwDesiredAccess, bool bInheritHandle, int dwProcessId);

        [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
        private static extern bool QueryFullProcessImageNameW(
            IntPtr hProcess,
            int dwFlags,
            StringBuilder lpExeName,
            ref int lpdwSize);

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool CloseHandle(IntPtr hObject);

        public IAppProcessHandle StartApp(string exePath, string workingDir, string arguments)
        {
            ProcessStartInfo psi = new ProcessStartInfo
            {
                FileName = exePath,
                WorkingDirectory = workingDir,
                Arguments = arguments ?? string.Empty,
                UseShellExecute = false
            };
            Process proc = Process.Start(psi);
            return proc == null ? null : new RealProcessHandle(proc);
        }

        public IAppProcessHandle FindRunningApp(string exePath)
        {
            List<Process> matching = FindMatchingProcesses(exePath);
            if (matching.Count == 0)
            {
                return null;
            }
            Process chosen = matching[0];
            for (int i = 1; i < matching.Count; i++)
            {
                matching[i].Dispose();
            }
            return new RealProcessHandle(chosen);
        }

        public bool StopRunningApps(string exePath)
        {
            List<Process> matching = FindMatchingProcesses(exePath);
            bool allStopped = true;
            foreach (Process proc in matching)
            {
                try
                {
                    if (!proc.HasExited)
                    {
                        try { proc.CloseMainWindow(); }
                        catch { }
                        if (!proc.WaitForExit(2000))
                        {
                            proc.Kill();
                            if (!proc.WaitForExit(5000))
                            {
                                allStopped = false;
                            }
                        }
                    }
                }
                catch
                {
                    bool exited = false;
                    try { exited = proc.HasExited; }
                    catch { }
                    if (!exited) allStopped = false;
                }
                finally
                {
                    proc.Dispose();
                }
            }
            return allStopped;
        }

        private static List<Process> FindMatchingProcesses(string exePath)
        {
            List<Process> result = new List<Process>();
            string targetFull = Path.GetFullPath(exePath);
            string procName = Path.GetFileNameWithoutExtension(exePath);
            Process[] candidates = Process.GetProcessesByName(procName);
            foreach (Process proc in candidates)
            {
                bool exited = false;
                try { exited = proc.HasExited; }
                catch { }
                if (exited)
                {
                    proc.Dispose();
                    continue;
                }

                string candidatePath = TryGetProcessPath(proc);
                if (!string.IsNullOrEmpty(candidatePath) &&
                    string.Equals(Path.GetFullPath(candidatePath), targetFull, StringComparison.OrdinalIgnoreCase))
                {
                    result.Add(proc);
                }
                else
                {
                    proc.Dispose();
                }
            }
            return result;
        }

        private static string TryGetProcessPath(Process proc)
        {
            IntPtr handle = IntPtr.Zero;
            try
            {
                handle = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, false, proc.Id);
                if (handle != IntPtr.Zero)
                {
                    StringBuilder sb = new StringBuilder(1024);
                    int size = sb.Capacity;
                    if (QueryFullProcessImageNameW(handle, 0, sb, ref size))
                    {
                        return sb.ToString(0, size);
                    }
                }
            }
            catch { }
            finally
            {
                if (handle != IntPtr.Zero)
                {
                    CloseHandle(handle);
                }
            }

            try
            {
                return proc.MainModule != null ? proc.MainModule.FileName : null;
            }
            catch
            {
                return null;
            }
        }
    }

    internal sealed class TimeoutWebClient : WebClient
    {
        public int TimeoutMs { get; set; }

        public TimeoutWebClient(int timeoutMs)
        {
            TimeoutMs = timeoutMs;
        }

        protected override WebRequest GetWebRequest(Uri uri)
        {
            WebRequest request = base.GetWebRequest(uri);
            if (request != null)
            {
                request.Timeout = TimeoutMs;
                request.CachePolicy = new RequestCachePolicy(RequestCacheLevel.NoCacheNoStore);
                HttpWebRequest httpRequest = request as HttpWebRequest;
                if (httpRequest != null)
                {
                    httpRequest.ReadWriteTimeout = TimeoutMs * 2;
                }
            }
            return request;
        }
    }

    public sealed class LauncherOptions
    {
        public string AppDir { get; set; }
        public string ApiUrl { get; set; }
        public string AllowedUrlPrefix { get; set; }
        public string AssetName { get; set; }
        public int ApiTimeoutMs { get; set; }
        public int DownloadTimeoutMs { get; set; }
        public int CheckIntervalMs { get; set; }
        public string ForwardedArgs { get; set; }
        public bool CheckOnce { get; set; }
        public bool NoWatch { get; set; }
        public bool SkipStartupCheck { get; set; }
        public Action<string, string> FileCopier { get; set; }
        public bool SkipPayloadVersionCheck { get; set; }

        public LauncherOptions()
        {
            ApiUrl = "https://api.github.com/repos/pirncedark/afudesk/releases/latest";
            AllowedUrlPrefix = ReleaseParser.DefaultAllowedUrlPrefix;
            AssetName = ReleaseParser.DefaultAssetName;
            ApiTimeoutMs = 10000;
            DownloadTimeoutMs = 90000;
            CheckIntervalMs = 30 * 60 * 1000;
            ForwardedArgs = string.Empty;
        }
    }

    public enum UpdateStatus
    {
        UpToDate,
        Updated
    }

    public sealed class UpdateCheckResult
    {
        public UpdateStatus Status { get; private set; }
        public string PreviousVersion { get; private set; }
        public string CurrentVersion { get; private set; }

        private UpdateCheckResult(UpdateStatus status, string previousVersion, string currentVersion)
        {
            Status = status;
            PreviousVersion = previousVersion;
            CurrentVersion = currentVersion;
        }

        public static UpdateCheckResult UpToDate(string currentVersion)
        {
            return new UpdateCheckResult(UpdateStatus.UpToDate, currentVersion, currentVersion);
        }

        public static UpdateCheckResult Updated(string previousVersion, string currentVersion)
        {
            return new UpdateCheckResult(UpdateStatus.Updated, previousVersion, currentVersion);
        }
    }

    public sealed class LauncherService
    {
        private readonly LauncherOptions _options;
        private readonly IProcessHost _processHost;
        private readonly Func<DateTimeOffset> _utcNow;

        public LauncherService(
            LauncherOptions options,
            IProcessHost processHost = null,
            Func<DateTimeOffset> utcNow = null)
        {
            if (options == null) throw new ArgumentNullException("options");
            if (string.IsNullOrWhiteSpace(options.AppDir)) throw new ArgumentException("AppDir gerekli");
            _options = options;
            _processHost = processHost ?? new WindowsProcessHost();
            _utcNow = utcNow ?? (() => DateTimeOffset.UtcNow);
        }

        public string ExePath { get { return Path.Combine(_options.AppDir, "afudesk.exe"); } }
        public string VersionFilePath { get { return Path.Combine(_options.AppDir, "version.json"); } }
        public string LogFilePath { get { return Path.Combine(_options.AppDir, "launcher.log"); } }

        public static string GetCurrentVersion(string exePath, string versionFilePath)
        {
            if (!File.Exists(exePath))
            {
                return "0.0.0";
            }

            string exeVersion = UpdateApplier.ReadExeVersion(exePath);
            if (exeVersion != null)
            {
                return exeVersion;
            }

            if (File.Exists(versionFilePath))
            {
                try
                {
                    string content = File.ReadAllText(versionFilePath, Encoding.UTF8);
                    JavaScriptSerializer serializer = new JavaScriptSerializer();
                    Dictionary<string, object> dict = serializer.DeserializeObject(content) as Dictionary<string, object>;
                    if (dict != null)
                    {
                        object verObj;
                        if (dict.TryGetValue("version", out verObj))
                        {
                            string parsed = VersionComparer.Normalize(verObj as string);
                            if (parsed != null) return parsed;
                        }
                    }
                    Match m = Regex.Match(content, "\"version\"\\s*:\\s*\"([^\"]+)\"");
                    if (m.Success)
                    {
                        string regexParsed = VersionComparer.Normalize(m.Groups[1].Value);
                        if (regexParsed != null) return regexParsed;
                    }
                }
                catch { }
            }

            return "0.0.0";
        }

        public UpdateCheckResult CheckAndUpdateOnce(bool stopRunningBeforeApply)
        {
            string updateMutexName = BuildMutexName("Update", _options.AppDir);
            using (Mutex updateMutex = new Mutex(false, updateMutexName))
            {
                bool acquired = false;
                try
                {
                    try
                    {
                        acquired = updateMutex.WaitOne(TimeSpan.FromSeconds(120));
                    }
                    catch (AbandonedMutexException)
                    {
                        acquired = true;
                    }
                    if (!acquired)
                    {
                        throw new TimeoutException("Guncelleme kilidi alinamadi");
                    }

                    return CheckAndUpdateCore(stopRunningBeforeApply);
                }
                finally
                {
                    if (acquired)
                    {
                        try { updateMutex.ReleaseMutex(); }
                        catch { }
                    }
                }
            }
        }

        private UpdateCheckResult CheckAndUpdateCore(bool stopRunningBeforeApply)
        {
            if (UpdateApplier.CompletePendingRestore(_options.AppDir) != 0)
            {
                throw new IOException("Onceki guncellemenin geri yuklenmesi bekleniyor: " +
                    Path.Combine(_options.AppDir, UpdateApplier.PendingRestoreDirName));
            }
            EnableTls();
            string currentVersion = GetCurrentVersion(ExePath, VersionFilePath);

            string releaseJson;
            using (TimeoutWebClient client = new TimeoutWebClient(_options.ApiTimeoutMs))
            {
                client.Encoding = Encoding.UTF8;
                client.Headers.Add("User-Agent", "AfuDeskLauncher/2.0");
                client.Headers.Add("Accept", "application/vnd.github+json");
                releaseJson = client.DownloadString(_options.ApiUrl);
            }

            ReleaseInfo release = ReleaseParser.ParseLatestRelease(
                releaseJson,
                currentVersion,
                _options.AssetName,
                _options.AllowedUrlPrefix);

            long now = _utcNow().ToUnixTimeSeconds();
            if (release == null)
            {
                SaveVersion(VersionFilePath, currentVersion, now);
                return UpdateCheckResult.UpToDate(currentVersion);
            }

            string tempDir = Path.Combine(
                Path.GetTempPath(),
                "afudesk_update_" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(tempDir);
            string zipPath = Path.Combine(tempDir, _options.AssetName);
            string stageDir = Path.Combine(tempDir, "stage");
            string txId = Guid.NewGuid().ToString("N");
            string backupDir = Path.Combine(_options.AppDir, UpdateApplier.BackupDirPrefix + txId);
            try
            {
                string shaText;
                using (TimeoutWebClient client = new TimeoutWebClient(Math.Max(_options.ApiTimeoutMs, 15000)))
                {
                    client.Encoding = Encoding.UTF8;
                    client.Headers.Add("User-Agent", "AfuDeskLauncher/2.0");
                    shaText = client.DownloadString(release.ShaUrl);
                }
                string expectedSha = UpdateApplier.ParseSha256(shaText);

                using (TimeoutWebClient client = new TimeoutWebClient(_options.DownloadTimeoutMs))
                {
                    client.Headers.Add("User-Agent", "AfuDeskLauncher/2.0");
                    client.DownloadFile(release.ZipUrl, zipPath);
                }

                long actualSize = new FileInfo(zipPath).Length;
                if (actualSize != release.ZipSize)
                {
                    throw new InvalidDataException(string.Format(
                        "Paket boyutu uyusmuyor: beklenen {0}, alinan {1}",
                        release.ZipSize,
                        actualSize));
                }

                string actualSha = UpdateApplier.ComputeFileSha256(zipPath);
                if (!string.Equals(actualSha, expectedSha, StringComparison.OrdinalIgnoreCase))
                {
                    throw new InvalidDataException(string.Format(
                        "SHA-256 uyusmuyor: beklenen {0}, alinan {1}",
                        expectedSha,
                        actualSha));
                }

                ZipFile.ExtractToDirectory(zipPath, stageDir);
                string payloadRoot = UpdateApplier.ResolvePayloadRoot(stageDir);
                if (!_options.SkipPayloadVersionCheck)
                {
                    UpdateApplier.VerifyPayloadVersion(payloadRoot, release.Version);
                }

                if (stopRunningBeforeApply && !_processHost.StopRunningApps(ExePath))
                {
                    throw new InvalidOperationException("Uygulama kapanmadi; guncelleme ertelendi");
                }

                UpdateApplier.ApplyDirectoryWithRollback(payloadRoot, _options.AppDir, backupDir, _options.FileCopier);
                SaveVersion(VersionFilePath, release.Version, _utcNow().ToUnixTimeSeconds());
                LogLine("[UPDATE] " + currentVersion + " -> " + release.TagName);
                return UpdateCheckResult.Updated(currentVersion, release.Version);
            }
            finally
            {
                try
                {
                    UpdateApplier.DeleteDirectoryForce(backupDir);
                }
                catch { }
                try
                {
                    if (Directory.Exists(tempDir))
                    {
                        Directory.Delete(tempDir, true);
                    }
                }
                catch { }
            }
        }

        private IAppProcessHandle StartAfterRestore(CancellationToken? cancel)
        {
            using (Mutex updateMutex = new Mutex(false, BuildMutexName("Update", _options.AppDir)))
            {
                CancellationToken token = cancel.GetValueOrDefault();
                bool loggedPending = false;
                while (!token.IsCancellationRequested)
                {
                    bool acquired;
                    try { acquired = updateMutex.WaitOne(250); }
                    catch (AbandonedMutexException) { acquired = true; }
                    if (!acquired) continue;
                    int left;
                    try
                    {
                        left = UpdateApplier.CompletePendingRestore(_options.AppDir);
                        if (left == 0)
                        {
                            return File.Exists(ExePath)
                                ? _processHost.StartApp(ExePath, _options.AppDir, _options.ForwardedArgs)
                                : null;
                        }
                    }
                    finally { updateMutex.ReleaseMutex(); }
                    if (!loggedPending)
                    {
                        LogLine("[RESTORE] " + left + " dosya hala kilitli; kurtarma tamamlanana kadar baslatma ertelendi");
                        loggedPending = true;
                    }
                    if (_options.NoWatch) return null;
                    if (token.WaitHandle.WaitOne(500)) break;
                }
            }
            return null;
        }

        public void RunWithPeriodicChecks(CancellationToken? cancel = null)
        {
            UpdateApplier.CleanupOldLaunchers(_options.AppDir);

            bool startupUpdated = false;
            if (!_options.SkipStartupCheck)
            {
                try
                {
                    UpdateCheckResult startupCheck = CheckAndUpdateOnce(true);
                    startupUpdated = startupCheck.Status == UpdateStatus.Updated;
                }
                catch (Exception ex)
                {
                    LogLine("[ERROR] " + ex);
                }
            }

            IAppProcessHandle running = null;
            try { running = StartAfterRestore(cancel); }
            catch (Exception ex) { LogLine("[LAUNCH ERROR] " + ex); }

            if (_options.NoWatch || running == null)
            {
                if (running != null) running.Dispose();
                return;
            }

            string watchMutexName = BuildMutexName("Watch", _options.AppDir);
            using (Mutex watchMutex = new Mutex(false, watchMutexName))
            {
                bool hasWatchLock = false;
                try
                {
                    try
                    {
                        hasWatchLock = watchMutex.WaitOne(startupUpdated ? 1500 : 200);
                    }
                    catch (AbandonedMutexException)
                    {
                        hasWatchLock = true;
                    }

                    if (!hasWatchLock)
                    {
                        running.Dispose();
                        return;
                    }

                    while (running != null && !(cancel.HasValue && cancel.Value.IsCancellationRequested))
                    {
                        bool exited = WaitProcessOrInterval(running, _options.CheckIntervalMs, cancel);
                        if (cancel.HasValue && cancel.Value.IsCancellationRequested)
                        {
                            break;
                        }

                        if (exited)
                        {
                            running.Dispose();
                            running = _processHost.FindRunningApp(ExePath);
                            if (running == null)
                            {
                                break;
                            }
                            continue;
                        }

                        try
                        {
                            UpdateCheckResult check = CheckAndUpdateOnce(true);
                            if (check.Status == UpdateStatus.Updated)
                            {
                                running.Dispose();
                                running = null;
                                running = StartAfterRestore(cancel);
                            }
                        }
                        catch (Exception ex)
                        {
                            LogLine("[PERIODIC ERROR] " + ex);
                            if (running == null || running.WaitForExit(0))
                            {
                                if (running != null)
                                {
                                    running.Dispose();
                                    running = null;
                                }
                                running = _processHost.FindRunningApp(ExePath);
                                if (running == null)
                                {
                                    try
                                    {
                                        running = StartAfterRestore(cancel);
                                    }
                                    catch (Exception startEx)
                                    {
                                        LogLine("[LAUNCH ERROR] " + startEx);
                                    }
                                }
                            }
                        }
                    }
                }
                finally
                {
                    if (running != null)
                    {
                        running.Dispose();
                    }
                    if (hasWatchLock)
                    {
                        try { watchMutex.ReleaseMutex(); }
                        catch { }
                    }
                }
            }
        }

        private static bool WaitProcessOrInterval(IAppProcessHandle handle, int intervalMs, CancellationToken? cancel)
        {
            if (!cancel.HasValue)
            {
                return handle.WaitForExit(intervalMs);
            }
            int remaining = Math.Max(1, intervalMs);
            while (remaining > 0)
            {
                if (cancel.Value.IsCancellationRequested)
                {
                    return false;
                }
                int slice = Math.Min(remaining, 100);
                if (handle.WaitForExit(slice))
                {
                    return true;
                }
                remaining -= slice;
            }
            return false;
        }

        private static void EnableTls()
        {
            try
            {
                ServicePointManager.SecurityProtocol |= (SecurityProtocolType)3072;
            }
            catch { }
            try
            {
                ServicePointManager.SecurityProtocol |= (SecurityProtocolType)12288;
            }
            catch { }
        }

        private static string BuildMutexName(string kind, string appDir)
        {
            string normalized = Path.GetFullPath(appDir).TrimEnd('\\', '/').ToLowerInvariant();
            using (SHA256 sha = SHA256.Create())
            {
                byte[] hash = sha.ComputeHash(Encoding.UTF8.GetBytes(normalized));
                string hex = BitConverter.ToString(hash).Replace("-", string.Empty).Substring(0, 16);
                return "Local\\AfuDesk.Launcher." + kind + "." + hex;
            }
        }

        public void LogLine(string message)
        {
            try
            {
                string line = _utcNow().UtcDateTime.ToString("s") + " " + message + Environment.NewLine;
                File.AppendAllText(LogFilePath, line, Encoding.UTF8);
            }
            catch { }
        }

        private static void SaveVersion(string versionFile, string version, long timestamp)
        {
            try
            {
                string json = "{\n  \"version\": \"" + version + "\",\n  \"last_check\": " + timestamp + "\n}";
                File.WriteAllText(versionFile, json, Encoding.UTF8);
            }
            catch { }
        }
    }

    public static class Program
    {
        [STAThread]
        public static void Main(string[] args)
        {
            LauncherOptions options = ParseOptions(
                AppDomain.CurrentDomain.BaseDirectory.TrimEnd('\\', '/'),
                args ?? new string[0]);

            LauncherService service = new LauncherService(options);
            if (options.CheckOnce)
            {
                Environment.ExitCode = RunCheckOnce(service);
                return;
            }

            service.RunWithPeriodicChecks();
        }
        public static int RunCheckOnce(LauncherService service)
        {
            try
            {
                service.CheckAndUpdateOnce(true);
                return 0;
            }
            catch (Exception ex)
            {
                service.LogLine("[ERROR] " + ex);
                return 1;
            }
        }

        public static LauncherOptions ParseOptions(string appDir, string[] args)
        {
            LauncherOptions options = new LauncherOptions();
            options.AppDir = appDir;

            string envInterval = Environment.GetEnvironmentVariable("AFUDESK_LAUNCHER_CHECK_INTERVAL_MS");
            int parsedEnv;
            if (!string.IsNullOrWhiteSpace(envInterval) && int.TryParse(envInterval, out parsedEnv) && parsedEnv > 0)
            {
                options.CheckIntervalMs = parsedEnv;
            }

            List<string> forwarded = new List<string>();
            foreach (string raw in args)
            {
                if (raw == "--update" || raw == "--force-check")
                {
                    continue;
                }
                if (raw == "--check-once")
                {
                    options.CheckOnce = true;
                    continue;
                }
                if (raw == "--no-watch")
                {
                    options.NoWatch = true;
                    continue;
                }
                if (raw == "--skip-startup-check")
                {
                    options.SkipStartupCheck = true;
                    continue;
                }
                if (raw.StartsWith("--check-interval-ms=", StringComparison.OrdinalIgnoreCase))
                {
                    int val;
                    if (int.TryParse(raw.Substring("--check-interval-ms=".Length), out val) && val > 0)
                    {
                        options.CheckIntervalMs = val;
                    }
                    continue;
                }
                forwarded.Add(QuoteArgument(raw));
            }
            options.ForwardedArgs = string.Join(" ", forwarded.ToArray());
            return options;
        }

        private static string QuoteArgument(string arg)
        {
            if (string.IsNullOrEmpty(arg)) return "\"\"";
            if (arg.IndexOfAny(new[] { ' ', '\t', '"' }) < 0) return arg;
            StringBuilder quoted = new StringBuilder().Append('"');
            int backslashes = 0;
            foreach (char ch in arg)
            {
                if (ch == '\\')
                {
                    backslashes++;
                    continue;
                }
                quoted.Append('\\', ch == '"' ? 2 * backslashes + 1 : backslashes);
                quoted.Append(ch);
                backslashes = 0;
            }
            return quoted.Append('\\', 2 * backslashes).Append('"').ToString();
        }
    }
}
