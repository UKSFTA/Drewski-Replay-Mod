using System;
using System.Collections.Generic;
using System.IO;
using System.Text;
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
        // A dedicated server package carries the same animation archive, so it
        // serves a caller that reads no other client file.
        internal const string ServerFolder="Arma 3 Server";
        internal const string AppManifest="appmanifest_107410.acf";

        public static string Find(string explicitPath,string executableDirectory) {
            return Find(explicitPath,executableDirectory,SteamRoots(),true);
        }

        public static string Find(string explicitPath,string executableDirectory,string[] steamRoots) {
            return Find(explicitPath,executableDirectory,steamRoots,true);
        }

        // animationArchiveOnly lets a dedicated-server install answer the search.
        // The converter reads nothing else from the game folder.
        public static string Find(string explicitPath,string executableDirectory,string[] steamRoots,bool animationArchiveOnly) {
            if (explicitPath!=null && explicitPath.Length>0) {
                string chosen=Validate(explicitPath);
                if (chosen==null) throw new CliException(CliException.NotFound,"Arma 3 game folder not found: "+Path.GetFullPath(explicitPath)+". Name a folder that holds "+Probe+".");
                return chosen;
            }
            Search search=Plan(explicitPath,executableDirectory,steamRoots,animationArchiveOnly);
            foreach (string candidate in search.Candidates) {
                string chosen=Validate(candidate);
                if (chosen!=null) return chosen;
            }
            throw new CliException(CliException.NotFound,Miss(search));
        }

        public static List<string> Candidates(string explicitPath,string executableDirectory,string[] steamRoots) {
            return Plan(explicitPath,executableDirectory,steamRoots,true).Candidates;
        }

        // Ordered routes: the tool's own folder, ARMA3_PATH, a server install
        // beside the tool, then each Steam library. The install folder name comes
        // from Steam's own manifest, so a renamed library still resolves.
        static Search Plan(string explicitPath,string executableDirectory,string[] steamRoots,bool animationArchiveOnly) {
            var search=new Search();
            Add(search.Candidates,explicitPath);
            Add(search.Candidates,Environment.GetEnvironmentVariable("ARMA3_PATH"));
            Add(search.Candidates,executableDirectory);
            if (!String.IsNullOrEmpty(executableDirectory)) Add(search.Candidates,Path.GetDirectoryName(Path.GetFullPath(executableDirectory)));
            if (!String.IsNullOrEmpty(executableDirectory)) Add(search.Candidates,Path.GetDirectoryName(Path.GetDirectoryName(Path.GetFullPath(executableDirectory))));
            if (steamRoots!=null) {
                foreach (string root in steamRoots) {
                    if (String.IsNullOrEmpty(root)) continue;
                    Add(search.Roots,root);
                    AddLibrary(search,root,animationArchiveOnly);
                    string manifest=Path.Combine(root,"steamapps","libraryfolders.vdf");
                    string text=ReadText(manifest);
                    if (text==null) continue;
                    Add(search.Manifests,manifest);
                    foreach (string library in Libraries(text)) AddLibrary(search,library,animationArchiveOnly);
                }
            }
            if (OperatingSystem.IsWindows()) {
                Add(search.Candidates,RegistryGame(@"SOFTWARE\WOW6432Node\bohemia interactive\arma 3"));
                Add(search.Candidates,RegistryGame(@"SOFTWARE\bohemia interactive\arma 3"));
            }
            return search;
        }

        // A library path in Steam's list names the folder that holds steamapps.
        // A prefix root keeps its client files in a .steam folder and records
        // that folder, so the parent is the library in that layout.
        static void AddLibrary(Search search,string library,bool animationArchiveOnly) {
            if (String.IsNullOrEmpty(library)) return;
            foreach (string root in LibraryRoots(library)) {
                Add(search.LibraryRoots,root);
                Add(search.Candidates,Path.Combine(root,"steamapps","common",InstallDirectory(root)));
                Add(search.Candidates,Path.Combine(root,"steamapps","common",InstallFolder));
                if (animationArchiveOnly) Add(search.Candidates,Path.Combine(root,"steamapps","common",ServerFolder));
            }
        }

        static List<string> LibraryRoots(string library) {
            var roots=new List<string>();
            string named=library.TrimEnd(Path.DirectorySeparatorChar,Path.AltDirectorySeparatorChar);
            Add(roots,named);
            if (String.Equals(Path.GetFileName(named),".steam",StringComparison.OrdinalIgnoreCase))
                Add(roots,Path.GetDirectoryName(named));
            return roots;
        }

        // A missing, unreadable or damaged list must not stop the search: the
        // root itself is still probed, and the caller still reports a useful miss.
        static string ReadText(string path) {
            try {
                if (!File.Exists(path)) return null;
                return File.ReadAllText(path);
            } catch (IOException) {
                return null;
            } catch (UnauthorizedAccessException) {
                return null;
            }
        }

        // Steam keeps one "path" key for the root and for each library. The file
        // is a nested map of quoted strings, parsed here so no dependency is
        // added and a truncated file yields the paths it did hold.
        public static List<string> Libraries(string manifest) {
            var libraries=new List<string>();
            if (String.IsNullOrEmpty(manifest)) return libraries;
            var pairs=new List<KeyValuePair<string,string>>();
            Pairs(manifest,pairs);
            foreach (KeyValuePair<string,string> pair in pairs) {
                if (!String.Equals(pair.Key,"path",StringComparison.OrdinalIgnoreCase)) continue;
                if (pair.Value.Length>0 && !libraries.Contains(pair.Value)) libraries.Add(pair.Value);
            }
            return libraries;
        }

        static void Pairs(string text,List<KeyValuePair<string,string>> pairs) {
            int i=0;
            while (i<text.Length) {
                char c=text[i];
                if (Char.IsWhiteSpace(c)) { i++; continue; }
                if (c=='{' || c=='}') { i++; continue; }
                if (c=='/' && i+1<text.Length && text[i+1]=='/') {
                    while (i<text.Length && text[i]!='\n') i++;
                    continue;
                }
                if (c!='"') { i++; continue; }
                string key=Quoted(text,ref i);
                if (key==null) return;
                int after=SkipSpace(text,i);
                if (after<text.Length && text[after]=='"') {
                    i=after;
                    string value=Quoted(text,ref i);
                    if (value==null) return;
                    pairs.Add(new KeyValuePair<string,string>(key,value));
                }
            }
        }

        static int SkipSpace(string text,int i) {
            while (i<text.Length && Char.IsWhiteSpace(text[i])) i++;
            return i;
        }

        // Reads one quoted string. A doubled backslash is the only escape Steam
        // writes, and any other escape keeps the character it protects.
        static string Quoted(string text,ref int i) {
            i++;
            var value=new StringBuilder();
            while (i<text.Length) {
                char c=text[i++];
                if (c=='"') return value.ToString();
                if (c=='\\' && i<text.Length) {
                    char next=text[i++];
                    if (next=='n') value.Append('\n');
                    else if (next=='t') value.Append('\t');
                    else value.Append(next);
                    continue;
                }
                value.Append(c);
            }
            return null;
        }

        // The message names every route tried, so a user can see which library
        // Steam reported and whether Steam reported any library at all.
        static string Miss(Search search) {
            var parts=new List<string>();
            parts.Add("Arma 3 game folder not found. Set --game or ARMA3_PATH to a folder that holds "+Probe+".");
            parts.Add("Tried: "+String.Join(", ",search.Candidates.ToArray())+".");
            if (search.LibraryRoots.Count>0) parts.Add("Steam libraries: "+String.Join(", ",search.LibraryRoots.ToArray())+".");
            if (search.Manifests.Count>0) parts.Add("Read "+String.Join(", ",search.Manifests.ToArray())+".");
            else parts.Add("No libraryfolders.vdf was readable"+(search.Roots.Count>0 ? " under "+String.Join(", ",search.Roots.ToArray()) : String.Empty)+".");
            return String.Join(" ",parts.ToArray());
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
            // A wrapper or a portable install names its root; both layouts keep
            // libraryfolders.vdf under steamapps.
            string named=Environment.GetEnvironmentVariable("STEAM_ROOT");
            if (!String.IsNullOrEmpty(named)) {
                Existing(roots,named);
                Existing(roots,Path.Combine(named,"steam"));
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

        static void Existing(List<string> roots,string root) {
            if (String.IsNullOrEmpty(root)) return;
            if (!Directory.Exists(root)) return;
            if (!roots.Contains(root)) roots.Add(root);
        }

        static void Add(List<string> candidates,string candidate) {
            if (String.IsNullOrEmpty(candidate)) return;
            if (!candidates.Contains(candidate)) candidates.Add(candidate);
        }

        // What the search looked at, so a miss can name every route and say
        // whether any Steam library list was readable.
        sealed class Search {
            internal readonly List<string> Candidates=new List<string>();
            internal readonly List<string> Roots=new List<string>();
            internal readonly List<string> LibraryRoots=new List<string>();
            internal readonly List<string> Manifests=new List<string>();
        }
    }
}
