using System;
using System.Collections.Generic;
using System.IO;
using System.Text;
using System.Text.RegularExpressions;

namespace Bellum.Cli {
    // Chooses the recording when the caller names a folder: the newest plain log
    // that holds both markers a finished round leaves behind. The sidecar uses
    // the same two markers before it converts a shared server log.
    internal static class Selection {
        internal static readonly Regex EndRow=new Regex("BAR1\\|\\[\\d+,\\[\"\"end\"\"");
        internal const string HealthMarker="BELLUM_RECORDER_HEALTH|END";
        static readonly string[] Plain=new string[]{".rpt",".log",".txt"};

        public static string Resolve(string input) {
            string path=Path.GetFullPath(input);
            if (Directory.Exists(path)) return Newest(path);
            if (!File.Exists(path)) throw new CliException(CliException.NotFound,"Not found: "+path+". Choose a log file or a folder of logs.");
            return path;
        }

        public static bool IsPlain(string file) {
            foreach (string extension in Plain)
                if (file.EndsWith(extension,StringComparison.OrdinalIgnoreCase)) return true;
            return false;
        }

        // True when the file ends a round: an end row and the closing health row.
        public static bool Finished(string file) {
            bool end=false, health=false;
            using (var reader=new StreamReader(file,Encoding.UTF8,true,65536)) {
                string line;
                while ((line=reader.ReadLine())!=null) {
                    if (!end && line.IndexOf("BAR1|[",StringComparison.Ordinal)>=0 && EndRow.IsMatch(line)) end=true;
                    if (!health && line.IndexOf(HealthMarker,StringComparison.Ordinal)>=0) health=true;
                    if (end && health) return true;
                }
            }
            return end && health;
        }

        static string Newest(string directory) {
            var files=new List<string>();
            foreach (string file in Directory.GetFiles(directory))
                if (IsPlain(file)) files.Add(file);
            if (files.Count==0)
                throw new CliException(CliException.NotFound,"No log in "+directory+". Add a .rpt, .log or .txt file and run convert again.");
            files.Sort(delegate(string left,string right) {
                int order=File.GetLastWriteTimeUtc(right).CompareTo(File.GetLastWriteTimeUtc(left));
                return order!=0 ? order : String.CompareOrdinal(right,left);
            });
            foreach (string file in files)
                if (Finished(file)) return file;
            throw new CliException(CliException.NotFound,Missing(directory,files));
        }

        // One line, so a failed selection reads as a single clear sentence.
        static string Missing(string directory,List<string> files) {
            int shown=files.Count<3 ? files.Count : 3;
            var parts=new List<string>();
            for (int i=0;i<shown;i++) {
                bool end=false, health=false;
                Status(files[i],out end,out health);
                string missing = !end && !health ? "no end row and no health marker"
                    : !end ? "no end row" : "no health marker";
                parts.Add(Path.GetFileName(files[i])+" has "+missing);
            }
            return "No finished log in "+directory+": "+String.Join(", ",parts.ToArray())+". A finished log holds a BAR1 end row and "+HealthMarker+".";
        }

        static void Status(string file,out bool end,out bool health) {
            end=false;
            health=false;
            using (var reader=new StreamReader(file,Encoding.UTF8,true,65536)) {
                string line;
                while ((line=reader.ReadLine())!=null) {
                    if (!end && line.IndexOf("BAR1|[",StringComparison.Ordinal)>=0 && EndRow.IsMatch(line)) end=true;
                    if (!health && line.IndexOf(HealthMarker,StringComparison.Ordinal)>=0) health=true;
                    if (end && health) return;
                }
            }
        }
    }
}
