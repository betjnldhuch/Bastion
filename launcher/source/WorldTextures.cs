using System;
using System.Collections.Generic;
using System.IO;
using System.Net;
using System.IO.Compression;
using System.Linq;
using System.Text;
using System.Text.RegularExpressions;

namespace BastionLauncher
{
    static partial class ClientPack
    {
        const string Releases = "https://github.com/betjnldhuch/Bastion/releases/download/";

        public static void SyncWorld(string gta, Action<string> progress)
        {
            string[] lines = Remote.FetchText(Releases + "texture-channel/current.txt", 12000)
                .Trim().Replace("\r", "").Split('\n');
            if (!Regex.IsMatch(lines[0], @"^bastion-textures-v1 textures-[0-9a-f]{12}$"))
                throw new InvalidDataException("Некорректный каталог текстур.");
            string tag = lines[0].Split(' ')[1];
            string state = Path.Combine(gta, BackupDir, "world-textures");
            Directory.CreateDirectory(state);
            string img = Path.Combine(gta, "models", "gta3.img");
            using (new FileStream(Path.Combine(state, "update.lock"), FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None))
            {
                string[] rows = lines.Where(s => s.StartsWith("pc ")).ToArray();
                if (rows.Length == 0) throw new InvalidDataException("Нет пакетов ПК.");
                string stamp = Path.Combine(state, "archive.txt");
                string identity = ArchiveIdentity(gta,img);
                bool valid = File.Exists(stamp) && File.ReadAllText(stamp) == identity;
                if (!valid) foreach (string marker in Directory.GetFiles(state, "auto-pc-*.zip.ok")) File.Delete(marker);
                int index = 0;
                foreach (string row in rows)
                {
                    index++;
                    string[] f = row.Split(' ');
                    long size;
                    if (f.Length != 4 || !Regex.IsMatch(f[1], @"^auto-pc-[0-9]{2}\.zip$") ||
                        !Hex64.IsMatch(f[2]) || !long.TryParse(f[3], out size) || size <= 0 || size > MaxFile)
                        throw new InvalidDataException("Некорректная часть пакета ПК.");
                    string marker = Path.Combine(state, f[1] + ".ok");
                    if (File.Exists(marker) && File.ReadAllText(marker) == f[2]) continue;
                    string tmp = Path.Combine(state, "download.tmp");
                    try
                    {
                        RetryWorldDownload(delegate {
                            Download(Releases + tag + "/" + f[1], tmp, size, delegate(long n) {
                                progress("Текстуры " + index + "/" + rows.Length + " · " + n * 100 / size + "%");
                            }, true);
                        }, delegate(int next) {
                            progress("Текстуры " + index + "/" + rows.Length + " · попытка " + next + "/4");
                            System.Threading.Thread.Sleep(1000 << (next - 2));
                        });
                        if (Sha256File(tmp) != f[2]) throw new InvalidDataException("Не совпала контрольная сумма текстур.");
                        ApplyWorldBundle(gta, img, tmp);
                        File.WriteAllText(marker, f[2]);
                        File.WriteAllText(stamp, ArchiveIdentity(gta,img));
                    }
                    finally { if (File.Exists(tmp)) File.Delete(tmp); }
                }
            }
        }

        internal static void RetryWorldDownload(Action download, Action<int> beforeRetry)
        {
            for (int attempt = 1; ; attempt++)
            {
                try { download(); return; }
                catch (WebException error)
                {
                    HttpWebResponse response = error.Response as HttpWebResponse;
                    int code = response == null ? 0 : (int)response.StatusCode;
                    bool retry = code == 408 || code == 429 || (code >= 500 && code <= 599)
                        || error.Status == WebExceptionStatus.Timeout
                        || error.Status == WebExceptionStatus.ReceiveFailure
                        || error.Status == WebExceptionStatus.ConnectionClosed
                        || error.Status == WebExceptionStatus.ConnectFailure
                        || error.Status == WebExceptionStatus.NameResolutionFailure;
                    if (!retry || attempt >= 4) throw;
                    beforeRetry(attempt + 1);
                }
            }
        }

        static void ApplyWorldBundle(string gta, string img, string zip)
        {
            bool modLoader = File.Exists(Path.Combine(gta, "modloader.asi"));
            using (ZipArchive bundle = ZipFile.OpenRead(zip))
            using (FileStream archive = new FileStream(img, FileMode.Open, modLoader ? FileAccess.Read : FileAccess.ReadWrite, FileShare.None))
            {
                int count;
                var directory = ReadDir(archive, out count).ToDictionary(e => e.Name, StringComparer.OrdinalIgnoreCase);
                foreach (var group in bundle.Entries.GroupBy(e => e.FullName.Split('/')[0]))
                {
                    if (!Regex.IsMatch(group.Key, @"^[A-Za-z0-9_#@() -]{1,20}\.txd$", RegexOptions.IgnoreCase))
                        throw new InvalidDataException("Некорректное имя TXD.");
                    ImgEntry entry;
                    if (!directory.TryGetValue(group.Key, out entry)) throw new InvalidDataException("Нет " + group.Key);
                    byte[] original = new byte[checked((int)entry.Sectors * Sector)];
                    archive.Position = (long)entry.Offset * Sector;
                    new BinaryReader(archive, Encoding.ASCII, true).ReadExactlyCompat(original);
                    var patches = new Dictionary<string,byte[]>(StringComparer.OrdinalIgnoreCase);
                    foreach (ZipArchiveEntry tex in group)
                    {
                        string[] path = tex.FullName.Split('/');
                        if (path.Length != 2 || !path[1].EndsWith(".tex") || tex.Length < 116 || tex.Length > 32*1024*1024)
                            throw new InvalidDataException("Некорректная запись текстуры.");
                        byte[] data = new byte[(int)tex.Length];
                        using (var input = new BinaryReader(tex.Open())) input.ReadExactlyCompat(data);
                        string name = Encoding.ASCII.GetString(data,32,32).TrimEnd('\0');
                        if (path[1] != name + ".tex" || BitConverter.ToUInt32(data,0) != 21 ||
                            BitConverter.ToUInt32(data,4) != data.Length-12) throw new InvalidDataException("Повреждена текстура.");
                        patches.Add(name,data);
                    }
                    string overlay = Path.Combine(gta,"modloader","Bastion-World",group.Key);
                    if (modLoader)
                    {
                        Directory.CreateDirectory(Path.GetDirectoryName(overlay));
                        byte[] prior = File.Exists(overlay) ? File.ReadAllBytes(overlay) : original;
                        byte[] next = MergeWorldDictionary(prior,patches);
                        if (!prior.SequenceEqual(next) || !File.Exists(overlay))
                        {
                            string saved = Path.Combine(gta, BackupDir, "world-overlays", group.Key);
                            if (File.Exists(overlay) && !File.Exists(saved))
                            {
                                Directory.CreateDirectory(Path.GetDirectoryName(saved));
                                StoreWorldFile(saved,prior);
                            }
                            StoreWorldFile(overlay,next);
                        }
                        continue;
                    }
                    byte[] updated = MergeWorldDictionary(original,patches);
                    string backup = Path.Combine(gta,BackupDir,"models","gta3.img",group.Key);
                    Directory.CreateDirectory(Path.GetDirectoryName(backup));
                    if (!File.Exists(backup)) StoreWorldFile(backup,original);
                    // Switch the IMG directory only after writing a complete replacement.
                    if (!original.Take(updated.Length).SequenceEqual(updated))
                    {
                        uint sectors = SectorsFor(updated.Length);
                        if (sectors>65535) throw new InvalidDataException("TXD слишком большой.");
                        entry.Offset=Append(archive,updated); archive.Flush(true);
                        entry.Sectors=sectors; WriteDirEntry(archive,entry); archive.Flush(true);
                    }
                }
            }
        }

        static string ArchiveIdentity(string gta, string img)
        {
            bool overlay = File.Exists(Path.Combine(gta,"modloader.asi"));
            return File.GetLastWriteTimeUtc(img).Ticks + "/" + new FileInfo(img).Length + "/" + (overlay ? Directory.Exists(Path.Combine(gta,"modloader","Bastion-World")).ToString() : "IMG");
        }

        static byte[] MergeWorldDictionary(byte[] data, Dictionary<string,byte[]> patches)
        {
            if (data.Length<12 || BitConverter.ToUInt32(data,0)!=22) throw new InvalidDataException("Повреждён TXD.");
            int end=checked(12+(int)BitConverter.ToUInt32(data,4));
            if (end>data.Length) throw new EndOfStreamException();
            var found=new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            using (var result=new MemoryStream())
            {
                result.Write(data,0,12);
                for (int p=12;p<end;)
                {
                    if (end-p<12) throw new InvalidDataException();
                    int len=checked(12+(int)BitConverter.ToUInt32(data,p+4));
                    if (len>end-p) throw new InvalidDataException();
                    string name=BitConverter.ToUInt32(data,p)==21 && len>=64 ? Encoding.ASCII.GetString(data,p+32,32).TrimEnd('\0') : "";
                    byte[] replacement;
                    if (patches.TryGetValue(name,out replacement)) { result.Write(replacement,0,replacement.Length); found.Add(name); }
                    else result.Write(data,p,len);
                    p+=len;
                }
                if (found.Count!=patches.Count) throw new InvalidDataException("Состав TXD не совпадает с пакетом.");
                byte[] output=result.ToArray();
                BitConverter.GetBytes((uint)(output.Length-12)).CopyTo(output,4);
                return output;
            }
        }

        static void StoreWorldFile(string path, byte[] data)
        {
            string tmp=path+"."+Guid.NewGuid().ToString("N")+".tmp";
            try { File.WriteAllBytes(tmp,data); if (File.Exists(path)) File.Replace(tmp,path,null); else File.Move(tmp,path); }
            finally { if (File.Exists(tmp)) File.Delete(tmp); }
        }
        static void ReadExactlyCompat(this BinaryReader reader, byte[] data)
        {
            int pos=0;
            while (pos<data.Length) { int n=reader.Read(data,pos,data.Length-pos); if(n==0) throw new EndOfStreamException(); pos+=n; }
        }
    }
}
