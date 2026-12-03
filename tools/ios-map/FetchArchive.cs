// Compile with the normal launcher sources in place of its build-time Secrets.cs.
// Read-only distribution credentials are supplied to this process by Actions.
using System;
using System.IO;

namespace BastionLauncher
{
    static class Secrets
    {
        static string Read(string key) { return (Environment.GetEnvironmentVariable(key) ?? "").Trim(); }
        public static readonly string GameUrl = Read("BASTION_GAME_URL");
        public static readonly string GameMd5 = Read("BASTION_GAME_MD5");
        public static readonly string B2KeyId = Read("BASTION_B2_KEY_ID");
        public static readonly string B2Key = Read("BASTION_B2_KEY");
        public static readonly string GitHubToken = Read("BASTION_GH_TOKEN");
        public static readonly string DownloadKey = Read("BASTION_DOWNLOAD_KEY");
    }

    static class FetchArchive
    {
        static int Main(string[] args)
        {
            if (args.Length != 1 || string.IsNullOrEmpty(Secrets.GameUrl))
            {
                Console.Error.WriteLine("Mobile archive source is not configured.");
                return 1;
            }
            try
            {
                GameInstaller.Fetch(Secrets.GameUrl, Secrets.GameMd5, Path.GetFullPath(args[0]), delegate(string _) {});
                return 0;
            }
            catch (Exception ex)
            {
                // Transport messages may contain private mirror or tokenized URLs.
                Console.Error.WriteLine("Mobile archive download or integrity check failed ({0}).", ex.GetType().Name);
                return 1;
            }
        }
    }
}
