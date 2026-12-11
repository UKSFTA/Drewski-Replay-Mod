using System;
using System.Collections.Generic;
using System.IO;
using System.Text;
using System.Text.RegularExpressions;

namespace Bellum.Cli {
    // Chooses the recording when the caller names a folder: the newest plain log
    // that holds both markers a finished round leaves behind. When no log finished,
    // the newest log a stop cut off is offered instead: it holds a heartbeat row
    // with data behind it, and the converter marks that round truncated.
    internal static class Selection {
        internal static readonly Regex EndRow=new Regex("BAR1\\|\\[\\d+,\\[\"\"end\"\"");
        internal const string HealthMarker="BELLUM_RECORDER_HEALTH|END";
        // A heartbeat names the replay time it printed at; a data row names the
        // replay time it recorded. Only the tags the converter counts as data are
        // read here, so both places apply one rule.
        static readonly Regex Heartbeat=new Regex("BELLUM_RECORDER_HEALTH\\|(\\d+)\\|");
        static readonly Regex DataRow=new Regex("BAR1\\|\\[\\d+,\\[\"\"?(?:entity|p|rm|rs|gone|killed|respawn)\"\"?,(\\d+)");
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

        // What a plain log holds: the BAR1 end row, the closing health row, the last
        // heartbeat in milliseconds, and the last replay time of a data row.
        internal struct Scan {
            public bool End, Closing, Heartbeat;
            public long Stamp, Data;
            // A heartbeat proves an end only while data kept arriving before it.
            public bool Live {
                get { return Heartbeat && Data>=Stamp-ReplayConverter.HealthSlackMs; }
            }
        }

        // True when the file ends a round: an end row and the closing health row.
        // The scan stops at the first line that proves it, so a folder of logs is
        // not read twice when one of them finished.
        public static bool Finished(string file) {
            bool end=false, closing=false;
            using (var reader=new StreamReader(file,Encoding.UTF8,true,65536)) {
                string line;
                while ((line=reader.ReadLine())!=null) {
                    if (!end && line.IndexOf("BAR1|[",StringComparison.Ordinal)>=0 && EndRow.IsMatch(line)) end=true;
                    if (!closing && line.IndexOf(HealthMarker,StringComparison.Ordinal)>=0) closing=true;
                    if (end && closing) return true;
                }
            }
            return end && closing;
        }

        internal static Scan Inspect(string file) {
            var scan=new Scan();
            using (var reader=new StreamReader(file,Encoding.UTF8,true,65536)) {
                string line;
                while ((line=reader.ReadLine())!=null) {
                    if (!scan.End && line.IndexOf("BAR1|[",StringComparison.Ordinal)>=0 && EndRow.IsMatch(line)) scan.End=true;
                    if (!scan.Closing && line.IndexOf(HealthMarker,StringComparison.Ordinal)>=0) scan.Closing=true;
                    if (line.IndexOf("BELLUM_RECORDER_HEALTH|",StringComparison.Ordinal)>=0) {
                        Match stamp=Heartbeat.Match(line);
                        if (stamp.Success) {
                            long ms;
                            if (Int64.TryParse(stamp.Groups[1].Value,System.Globalization.NumberStyles.None,System.Globalization.CultureInfo.InvariantCulture,out ms) && ms>=0) {
                                scan.Heartbeat=true;
                                scan.Stamp=ms;
                            }
                        }
                    }
                    if (line.IndexOf("BAR1|[",StringComparison.Ordinal)>=0) {
                        Match row=DataRow.Match(line);
                        if (row.Success) {
                            long at;
                            if (Int64.TryParse(row.Groups[1].Value,System.Globalization.NumberStyles.None,System.Globalization.CultureInfo.InvariantCulture,out at) && at>scan.Data) scan.Data=at;
                        }
                    }
                }
            }
            return scan;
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
            // A log that finished a round is the best evidence of a whole capture.
            foreach (string file in files)
                if (Finished(file)) return file;
            // Nothing finished: the newest cut-off log still has a heartbeat and data
            // behind it. The converter reads the same pair and marks it truncated.
            foreach (string file in files) {
                Scan scan=Inspect(file);
                if (scan.Heartbeat && scan.Live) return file;
            }
            throw new CliException(CliException.NotFound,Missing(directory,files));
        }

        // One line, so a failed selection reads as a single clear sentence.
        static string Missing(string directory,List<string> files) {
            int shown=files.Count<3 ? files.Count : 3;
            var parts=new List<string>();
            for (int i=0;i<shown;i++) {
                Scan scan=Inspect(files[i]);
                string missing;
                // "Closing health marker" is the END row, so a plain heartbeat in the
                // same sentence cannot be read as a health marker that is missing.
                if (!scan.End && !scan.Closing) missing="no end row and no closing health marker";
                else if (!scan.End) missing="no end row";
                else missing="no closing health marker";
                // A heartbeat that is present is named as present, with what it lacks.
                if (scan.Heartbeat && !scan.Live)
                    missing+=", and its last heartbeat at "+Clock(scan.Stamp)+" has no data in the "+(ReplayConverter.HealthSlackMs/1000)+" seconds before it";
                parts.Add(Path.GetFileName(files[i])+" has "+missing);
            }
            return "No finished log in "+directory+": "+String.Join(", ",parts.ToArray())+". A finished log holds a BAR1 end row and "+HealthMarker+". A log that a server stop cut off is accepted when its last heartbeat still has data behind it.";
        }

        // Recording time as HH:MM:SS, the form the export warning uses.
        static string Clock(long ms) {
            long total=ms/1000;
            return (total/3600).ToString("D2",System.Globalization.CultureInfo.InvariantCulture)+":"+
                (total/60%60).ToString("D2",System.Globalization.CultureInfo.InvariantCulture)+":"+
                (total%60).ToString("D2",System.Globalization.CultureInfo.InvariantCulture);
        }
    }
}
