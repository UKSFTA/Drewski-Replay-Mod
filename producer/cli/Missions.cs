using System;
using System.Collections.Generic;
using System.IO;

namespace Bellum.Cli {
    // Finds the Arma 3 missions folder a replay PBO belongs in: the Windows
    // Documents folder, or the Proton prefix that the Linux client writes to.
    // Proton keeps "Arma 3\missions" in lower case, so every step is resolved
    // case-insensitively.
    internal static class Missions {
        internal const string ProtonRelative="steamapps/compatdata/107410/pfx/drive_c/users/steamuser/Documents/Arma 3/Missions";

        public static string Find(string explicitPath) {
            return Find(explicitPath,GameLocator.SteamRoots());
        }

        public static string Find(string explicitPath,string[] steamRoots) {
            if (explicitPath!=null && explicitPath.Length>0) {
                string chosen=Path.GetFullPath(explicitPath);
                if (!Directory.Exists(chosen))
                    throw new CliException(CliException.NotFound,"Arma 3 missions folder not found: "+chosen+". Check the path and run the command again.");
                return chosen;
            }
            List<string> candidates=Candidates(steamRoots);
            foreach (string candidate in candidates) {
                string found=Resolve(candidate);
                if (found!=null) return found;
            }
            string proton=Proton(candidates);
            string windows=Windows();
            throw new CliException(CliException.NotFound,
                "No Arma 3 missions folder was found. Tried: "+
                (OperatingSystem.IsWindows() ? windows+", "+proton : proton+", "+windows)+
                ". Use --missions <folder> to name the folder yourself.");
        }

        public static List<string> Candidates(string[] steamRoots) {
            var candidates=new List<string>();
            // A Proton client reads the prefix, so the Documents folder of the
            // Linux host is not a candidate there.
            if (OperatingSystem.IsWindows()) Add(candidates,Windows());
            if (steamRoots!=null) {
                foreach (string root in steamRoots) {
                    if (String.IsNullOrEmpty(root)) continue;
                    var libraries=new List<string>();
                    libraries.Add(root);
                    string manifest=Path.Combine(root,"steamapps","libraryfolders.vdf");
                    if (File.Exists(manifest)) {
                        foreach (string library in GameLocator.Libraries(File.ReadAllText(manifest)))
                            if (!libraries.Contains(library)) libraries.Add(library);
                    }
                    foreach (string library in libraries) {
                        // No prefix means no Proton client wrote missions there,
                        // so the library cannot supply the folder.
                        string compatdata=Path.Combine(library,"steamapps","compatdata","107410");
                        if (!Directory.Exists(compatdata)) continue;
                        Add(candidates,Path.Combine(library,ProtonRelative.Replace('/',Path.DirectorySeparatorChar)));
                        string users=Path.Combine(library,"steamapps","compatdata","107410","pfx","drive_c","users");
                        if (!Directory.Exists(users)) continue;
                        foreach (string user in Directory.GetDirectories(users))
                            Add(candidates,Path.Combine(user,"Documents","Arma 3","Missions"));
                    }
                }
            }
            return candidates;
        }

        // Walks the candidate one segment at a time and takes a case-insensitive
        // match when the exact name is absent. Returns null at the first miss.
        public static string Resolve(string candidate) {
            string full=Path.GetFullPath(candidate);
            string anchor=Path.GetPathRoot(full);
            string current=anchor;
            string rest=full.Substring(anchor.Length).Trim(Path.DirectorySeparatorChar,Path.AltDirectorySeparatorChar);
            foreach (string part in rest.Split(new char[]{Path.DirectorySeparatorChar,Path.AltDirectorySeparatorChar})) {
                if (part.Length==0) continue;
                string next=Path.Combine(current,part);
                if (!Directory.Exists(next)) {
                    string match=null;
                    if (Directory.Exists(current)) {
                        foreach (string child in Directory.GetDirectories(current)) {
                            if (String.Equals(Path.GetFileName(child),part,StringComparison.OrdinalIgnoreCase)) { match=child; break; }
                        }
                    }
                    if (match==null) return null;
                    next=match;
                }
                current=next;
            }
            return current;
        }

        static string Proton(List<string> candidates) {
            string first=null;
            foreach (string candidate in candidates) {
                if (candidate.IndexOf("compatdata",StringComparison.Ordinal)<0) continue;
                if (first==null) first=candidate;
                int end=candidate.IndexOf("compatdata",StringComparison.Ordinal);
                if (Directory.Exists(candidate.Substring(0,end))) return candidate;
            }
            return first!=null ? first : ProtonRelative;
        }

        static string Windows() {
            if (!OperatingSystem.IsWindows()) return "Documents\\Arma 3\\Missions";
            string documents=Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments);
            if (String.IsNullOrEmpty(documents)) documents=Path.Combine(Environment.GetEnvironmentVariable("USERPROFILE")??String.Empty,"Documents");
            return Path.Combine(documents,"Arma 3","Missions");
        }

        static void Add(List<string> candidates,string candidate) {
            if (String.IsNullOrEmpty(candidate)) return;
            if (!candidates.Contains(candidate)) candidates.Add(candidate);
        }
    }
}
