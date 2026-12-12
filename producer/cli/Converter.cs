using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Threading;

namespace Bellum.Cli {
    // The conversion driver. Decode, export the mission timeline with the shared
    // MissionExporter, then hand the result to producer/export.cjs, which owns
    // the animation bake and the PBO writer.
    internal static class Converter {
        public static void Run(string input,string output,string game,string node,int session,bool recover,string bank) {
            string source=Path.GetFullPath(input);
            if (!File.Exists(source)) throw new CliException(CliException.NotFound,"Recording not found: "+source+". Choose a log file and run convert again.");
            string destination=Path.GetFullPath(output);
            if (source.EndsWith(".pbo",StringComparison.OrdinalIgnoreCase)) {
                if (session>1) throw new CliException(CliException.Usage,"A mission PBO holds one round. Convert it without --session.");
                ConvertPbo(source,destination,node,bank);
                return;
            }
            if (!Supported(source)) throw new CliException(CliException.NotFound,"Unsupported file. Choose a .rpt, .rpt.gz, .aar.gz, .brl, .log or prepared .pbo file.");
            string executable=HostTools.Node(node);
            string master=GameLocator.Find(game,HostTools.ToolDirectory());
            string tempRoot=Path.GetFullPath(Path.GetTempPath()).TrimEnd(Path.DirectorySeparatorChar,Path.AltDirectorySeparatorChar);
            string jobName="DrewskiReplay-"+Guid.NewGuid().ToString("N");
            string jobPath=Path.Combine(tempRoot,jobName);
            string job=Directory.CreateDirectory(jobPath).FullName;
            try {
                string recording=source;
                if (source.EndsWith(".log",StringComparison.OrdinalIgnoreCase)) recording=StageLog(source,job);
                else if (source.EndsWith(".brl",StringComparison.OrdinalIgnoreCase)) recording=Unpack(source,job);
                List<Round> rounds=Discover(recording,Path.Combine(job,"decoded"),session,recover);
                if (rounds.Count==0) throw new CliException(CliException.Failure,"No recorder session was found. Use the log from the server that hosted the round.");
                if (session>0) {
                    var found=new List<string>();
                    foreach (Round round in rounds) found.Add(round.Number.ToString(CultureInfo.InvariantCulture));
                    var selected=new List<Round>();
                    foreach (Round round in rounds) if (round.Number==session) selected.Add(round);
                    if (selected.Count==0) throw new CliException(CliException.Failure,"Round "+session.ToString(CultureInfo.InvariantCulture)+" is not in this log. Rounds in the log: "+String.Join(", ",found.ToArray()));
                    rounds=selected;
                }
                Directory.CreateDirectory(destination);
                string export=HostTools.Producer("export.cjs");
                // The stamp travels inside the replay, so a stale replay can name itself.
                string runtimeText=HostTools.ProducerText("runtime/replay/version.sqf");
                string runtimeRevision=runtimeText==null ? String.Empty : RuntimeRevision.Read(runtimeText);
                // Name the fault once: a conversion with no stamp cannot be checked later.
                if (runtimeText==null) Console.Error.WriteLine("Cannot read runtime/replay/version.sqf, so the converted replay carries no runtime revision.");
                foreach (Round round in rounds) {
                    Console.Out.WriteLine("Exporting round "+round.Number.ToString(CultureInfo.InvariantCulture));
                    string stage=Path.Combine(job,"session-"+round.Number.ToString(CultureInfo.InvariantCulture));
                    var exporter=new MissionExporter();
                    exporter.RecoverDamagedRows=recover;
                    exporter.RuntimeRevision=runtimeRevision;
                    exporter.Start(round.File,stage,String.Empty);
                    Wait(exporter);
                    string code=String.Format(CultureInfo.InvariantCulture,"{0}",round.Number);
                    int exitCode=HostTools.Run(executable,new string[]{export,exporter.Result,round.File,destination,stage,code,master});
                    if (exitCode!=0) throw new CliException(CliException.Failure,"Round "+code+" failed the check or the pack. Read the message above and correct the cause.");
                    RemoveStage(stage,job);
                }
            } finally {
                RemoveJob(job,tempRoot,jobName);
            }
        }

        static bool Supported(string source) {
            string[] extensions=new string[]{".rpt",".rpt.gz",".aar.gz",".brl",".log"};
            foreach (string extension in extensions)
                if (source.EndsWith(extension,StringComparison.OrdinalIgnoreCase)) return true;
            return false;
        }

        // The decoder reads .rpt only, so a .log capture is copied to a staged
        // .rpt in the job folder. The job folder is removed on every exit.
        static string StageLog(string source,string job) {
            string staged=Path.Combine(job,"recording.rpt");
            File.Copy(source,staged,true);
            Console.Out.WriteLine("Staged "+source+" as "+staged+". The converter reads .rpt files.");
            return staged;
        }

        // A single compressed round carries its number in the file name; a log or
        // an archive is decoded first, exactly as the PowerShell driver did.
        static List<Round> Discover(string recording,string decoded,int session,bool recover) {
            if (recording.EndsWith(".aar.gz",StringComparison.OrdinalIgnoreCase))
                return new List<Round>{ new Round(Decoder.Number(Path.GetFileName(recording)),recording) };
            return Decoder.Decode(recording,decoded,session,recover);
        }

        static string Unpack(string source,string job) {
            string unpack=Path.Combine(HostTools.ProducerDirectory(),"rpt","BellumArchive.exe");
            if (!File.Exists(unpack))
                throw new CliException(CliException.NotFound,"BellumArchive.exe is missing. Copy it from the recorder release into producer\\rpt, or convert the server log.");
            string recording=Path.Combine(job,"recording.rpt");
            if (HostTools.Run(unpack,new string[]{"unpack",source,recording})!=0)
                throw new CliException(CliException.Failure,"The old archive failed its check. Use the server log instead.");
            return recording;
        }

        static void ConvertPbo(string source,string destination,string node,string bank) {
            string executable=HostTools.Node(node);
            var arguments=new List<string>();
            arguments.Add(HostTools.Producer("portable/pack.cjs"));
            arguments.Add(source);
            arguments.Add("--out");
            arguments.Add(destination);
            if (!String.IsNullOrEmpty(bank)) {
                arguments.Add("--bank-dir");
                arguments.Add(Path.GetFullPath(bank));
            }
            if (HostTools.Run(executable,arguments.ToArray())!=0)
                throw new CliException(CliException.Failure,"This PBO did not convert. Use a 3.6.5 producer PBO with its bank, or install a replay PBO with replay.");
        }

        static void Wait(MissionExporter exporter) {
            int next=0;
            while (!exporter.Work.IsCompleted) {
                if (exporter.Clock.Elapsed.TotalSeconds>=next) {
                    Console.Out.WriteLine(String.Format(CultureInfo.InvariantCulture,"Building timeline - {0} - {1}%",exporter.Stage,exporter.Percent));
                    next+=5;
                }
                Thread.Sleep(150);
            }
            exporter.Finish();
        }

        static void RemoveStage(string stage,string job) {
            string owned=Path.GetFullPath(stage);
            if (String.Equals(Path.GetDirectoryName(owned),job,StringComparison.Ordinal) &&
                System.Text.RegularExpressions.Regex.IsMatch(Path.GetFileName(owned),"^session-\\d+$"))
                Directory.Delete(owned,true);
        }

        static void RemoveJob(string job,string tempRoot,string jobName) {
            string owned=Path.GetFullPath(job);
            if (!Directory.Exists(owned)) return;
            if (String.Equals(Path.GetDirectoryName(owned),tempRoot,StringComparison.Ordinal) &&
                String.Equals(Path.GetFileName(owned),jobName,StringComparison.Ordinal) &&
                System.Text.RegularExpressions.Regex.IsMatch(jobName,"^DrewskiReplay-[a-f0-9]{32}$"))
                Directory.Delete(owned,true);
        }
    }
}
