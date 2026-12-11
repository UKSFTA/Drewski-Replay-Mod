using System;
using System.Collections.Generic;
using System.IO;
using System.Text.RegularExpressions;

namespace Bellum.Cli {
    // Finds an Arma 3 install without the Windows registry on Linux. Every route
    // is validated the same way: an Addons folder holding anims_f_data.pbo,
    // matched case-insensitively because a server install may use lower case.
    internal static class GameLocator {
        internal const string Probe=@"Addons/anims_f_data.pbo";
        // The folder name the game ships with. Steam's manifest names the real
        // folder, so this is the fallback for a stripped library only.
        internal const string InstallFolder="Arma 3";
        internal const string AppManifest="appmanifest_107410.acf";

        public static string Find(string explicitPath,string executableDirectory) {
            return Find(explicitPath,executableDirectory,SteamRoots());
        }

        public static string Find(string explicitPath,string executableDirectory,string[] steamRoots) {
            if (explicitPath!=null && explicitPath.Length>0) {
                string chosen=Validate(explicitPath);
                if (chosen==null) throw new CliException(CliException.NotFound,"Choose your installed Arma 3 game folder. It should contain "+Probe+", which the producer reads to build replay animations. Not found: "+Path.GetFullPath(explicitPath));
                return chosen;
            }
            List<string> candidates=Candidates(explicitPath,executableDirectory,steamRoots);
            foreach (string candidate in candidates) {
                string chosen=Validate(candidate);
                if (chosen!=null) return chosen;
            }
            throw new CliException(CliException.NotFound,"Choose your installed Arma 3 game folder. It should contain "+Probe+", which the producer reads to build replay animations. Set --game or ARMA3_PATH, or install Arma 3 under a Steam library. Tried: "+String.Join(", ",candidates.ToArray())+".");
        }

        // Ordered routes: the tool's own folder, ARMA3_PATH, a server install
        // beside the tool, then each Steam library. The install folder name comes
        // from Steam's own manifest, so a renamed library still resolves.
        public static List<string> Candidates(string explicitPath,string executableDirectory,string[] steamRoots) {
            var candidates=new List<string>();
            Add(candidates,explicitPath);
            Add(candidates,Environment.GetEnvironmentVariable("ARMA3_PATH"));
            Add(candidates,executableDirectory);
            if (!String.IsNullOrEmpty(executableDirectory)) Add(candidates,Path.GetDirectoryName(Path.GetFullPath(executableDirectory)));
            if (!String.IsNullOrEmpty(executableDirectory)) Add(candidates,Path.GetDirectoryName(Path.GetDirectoryName(Path.GetFullPath(executableDirectory))));
            if (steamRoots!=null) {
                foreach (string root in steamRoots) {
                    if (String.IsNullOrEmpty(root)) continue;
                    Add(candidates,LibraryGame(root));
                    string manifest=Path.Combine(root,"steamapps","libraryfolders.vdf");
                    if (!File.Exists(manifest)) continue;
                    foreach (string library in Libraries(File.ReadAllText(manifest))) Add(candidates,LibraryGame(library));
                }
            }
            if (OperatingSystem.IsWindows()) {
                Add(candidates,RegistryGame(@"SOFTWARE\WOW6432Node\bohemia interactive\arma 3"));
                Add(candidates,RegistryGame(@"SOFTWARE\bohemia interactive\arma 3"));
            }
            return candidates;
        }

        // Steam keeps the same "path" key for the root and for each library.
        public static List<string> Libraries(string manifest) {
            var libraries=new List<string>();
            if (String.IsNullOrEmpty(manifest)) return libraries;
            foreach (Match match in Regex.Matches(manifest,"\"path\"\\s+\"([^\"]+)\"")) {
                string path=match.Groups[1].Value.Replace("\\\\","\\").Replace("//","/");
                if (path.Length>0 && !libraries.Contains(path)) libraries.Add(path);
            }
            return libraries;
        }

        // The install folder name lives in Steam's app manifest. A library with
        // no manifest, or one without the key, keeps the shipped folder name.
        public static string InstallDirectory(string library) {
            if (String.IsNullOrEmpty(library)) return InstallFolder;
            string manifest=Path.Combine(library,"steamapps",AppManifest);
            try {
                if (!File.Exists(manifest)) return InstallFolder;
                Match match=Regex.Match(File.ReadAllText(manifest),"\"installdir\"\\s+\"([^\"]*)\"");
                if (!match.Success) return InstallFolder;
                string folder=match.Groups[1].Value.Trim();
                return folder.Length>0 ? folder : InstallFolder;
            } catch (IOException) {
                return InstallFolder;
            } catch (UnauthorizedAccessException) {
                return InstallFolder;
            }
        }

        // Case-insensitive probe: a server install may ship addons/ in lower case.
        public static string Validate(string directory) {
            if (String.IsNullOrEmpty(directory) || !Directory.Exists(directory)) return null;
            string addons=null;
            foreach (string child in Directory.GetDirectories(directory)) {
                if (String.Equals(Path.GetFileName(child),"Addons",StringComparison.OrdinalIgnoreCase)) { addons=child; break; }
            }
            if (addons==null) return null;
            foreach (string file in Directory.GetFiles(addons)) {
                if (String.Equals(Path.GetFileName(file),"anims_f_data.pbo",StringComparison.OrdinalIgnoreCase))
                    return Path.GetFullPath(directory);
            }
            return null;
        }

        public static string[] SteamRoots() {
            return SteamRoots(null);
        }

        // A caller may pass a home directory, so a test can build a fake Steam
        // layout. Only folders that exist become roots: a listed root that is
        // absent would only produce candidates that cannot resolve.
        public static string[] SteamRoots(string home) {
            if (String.IsNullOrEmpty(home)) {
                home=Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
                if (String.IsNullOrEmpty(home)) home=Environment.GetEnvironmentVariable("HOME");
            }
            var roots=new List<string>();
            if (!String.IsNullOrEmpty(home)) {
                Existing(roots,Path.Combine(home,".steam","steam"));
                Existing(roots,Path.Combine(home,".local","share","Steam"));
                if (OperatingSystem.IsLinux()) {
                    Existing(roots,Path.Combine(home,".var","app","com.valvesoftware.Steam",".local","share","Steam"));
                    Existing(roots,Path.Combine(home,"snap","steam","common",".local","share","Steam"));
                }
            }
            string programFiles=Environment.GetEnvironmentVariable("ProgramFiles(x86)");
            if (!String.IsNullOrEmpty(programFiles)) Existing(roots,Path.Combine(programFiles,"Steam"));
            return roots.ToArray();
        }

        static string RegistryGame(string key) {
#pragma warning disable CA1416 // The caller checks OperatingSystem.IsWindows().
            object value=Microsoft.Win32.Registry.GetValue("HKEY_LOCAL_MACHINE\\"+key,"main",null);
#pragma warning restore CA1416
            return value as string;
        }

        // <library>/steamapps/common/<installdir>.
        static string LibraryGame(string library) {
            return Path.Combine(library,"steamapps","common",InstallDirectory(library));
        }

        static void Existing(List<string> roots,string root) {
            if (String.IsNullOrEmpty(root)) return;
            if (!Directory.Exists(root)) return;
            if (!roots.Contains(root)) roots.Add(root);
        }

        static void Add(List<string> candidates,string candidate) {
            if (String.IsNullOrEmpty(candidate)) return;
            if (!candidates.Contains(candidate)) candidates.Add(candidate);
        }
    }
}
