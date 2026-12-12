using System;
using System.Globalization;
using System.IO;
using System.Reflection;

namespace Bellum.Cli {
    internal static class Program {
        internal const int Success=CliException.Success, Usage=CliException.Usage, NotFound=CliException.NotFound, Failure=CliException.Failure;
        const string UsageText =
@"Usage: drewski-replay <verb> [options]

Workflow:
  record         <mission folder|mission.pbo> [--out <folder>] [--missions <folder>] [--local] [--node <path>]
  convert        <log|folder> [--out <folder>] [--game <path>] [--node <path>]
                 [--session <n>] [--recover] [--bank <folder>]
  replay         <replay PBO> [destination] [--missions <folder>] [--node <path>]

Advanced:
  decode         --input <recording> --output <folder> [--session <n>] [--recover]
  prepare        <mission folder> <destination> [--node <path>]

  --version      Print the tool version.
  --help         Print this text.";

        static int Main(string[] args) {
            try { return Run(args); }
            catch (CliException error) {
                Console.Error.WriteLine(error.Message);
                if (error.Code==Usage) Console.Error.WriteLine(UsageText);
                return error.Code;
            } catch (Exception error) {
                Console.Error.WriteLine(error.Message);
                return Failure;
            }
        }

        static int Run(string[] args) {
            if (args.Length==0) throw new CliException(Usage,"Choose a verb. Run --help to see the verbs.");
            string verb = args[0];
            if (verb=="help" || verb=="--help" || verb=="-h") { Console.Out.WriteLine(UsageText); return Success; }
            if (verb=="--version" || verb=="-v") { Console.Out.WriteLine("drewski-replay "+ToolVersion()); return Success; }
            if (verb=="decode") return DecodeCommand(args);
            if (verb=="convert") return ConvertCommand(args);
            if (verb=="record") return RecordCommand(args);
            if (verb=="prepare") return PackCommand(args,"prepare");
            if (verb=="replay") return ReplayCommand(args,false);
            if (verb=="install-replay") return ReplayCommand(args,true);
            throw new CliException(Usage,"Unknown verb: "+verb+". Run --help to see the verbs.");
        }

        static int DecodeCommand(string[] args) {
            string input=null, output=null;
            int session=0;
            bool recover=false;
            for (int i=1;i<args.Length;i++) {
                string name=Name(args[i]);
                if (name=="--input") input=Value(args,ref i,name);
                else if (name=="--output") output=Value(args,ref i,name);
                else if (name=="--session") session=Session(args,ref i,name);
                else if (name=="--recover") recover=true;
                else throw new CliException(Usage,"Unknown option for decode: "+name+". Run --help to see the options.");
            }
            if (input==null || output==null) throw new CliException(Usage,"Give decode --input and --output.");
            Decoder.Run(input,output,session,recover);
            return Success;
        }

        static int ConvertCommand(string[] args) {
            string input=null,output=null,game=null,node=null,bank=null;
            int session=0;
            bool recover=false;
            var positional=new System.Collections.Generic.List<string>();
            for (int i=1;i<args.Length;i++) {
                string name=Name(args[i]);
                if (name=="--input") input=Value(args,ref i,name);
                else if (name=="--out" || name=="--output") output=Value(args,ref i,name);
                else if (name=="--game") game=Value(args,ref i,name);
                else if (name=="--node") node=Value(args,ref i,name);
                else if (name=="--bank") bank=Value(args,ref i,name);
                else if (name=="--session") session=Session(args,ref i,name);
                else if (name=="--recover") recover=true;
                else if (name.Length>0 && name[0]=='-') throw new CliException(Usage,"Unknown option for convert: "+name+". Run --help to see the options.");
                else positional.Add(args[i]);
            }
            if (positional.Count>1) throw new CliException(Usage,"Give convert one log or one folder.");
            if (positional.Count==1) {
                if (input!=null) throw new CliException(Usage,"Give the log once, as a path or with --input.");
                input=positional[0];
            }
            if (input==null) throw new CliException(Usage,"Give convert a log or a folder of logs.");
            string recording=Selection.Resolve(input);
            // The folder case picks the newest finished log. A run without --out
            // keeps the replays beside the input, not in the caller's folder.
            output=output==null ? Beside(input) : Path.GetFullPath(output);
            Directory.CreateDirectory(output);
            Console.Out.WriteLine("Output folder: "+output);
            Converter.Run(recording,output,game,node,session,recover,bank);
            return Success;
        }

        // A default output folder sits beside the input, so a plain run names
        // the log and nothing else. A folder the tool cannot write falls back
        // to the caller's folder, because a conversion with no output is useless.
        static string Beside(string input) {
            string full=Path.GetFullPath(input);
            string parent=Directory.Exists(full) ? full : Path.GetDirectoryName(full);
            string wanted=Path.Combine(parent,"replays");
            string fallback=Path.Combine(Environment.CurrentDirectory,"replays");
            if (Writable(wanted)) return Path.GetFullPath(wanted);
            Console.Out.WriteLine("Cannot write to "+wanted+". Using "+fallback+" instead.");
            Directory.CreateDirectory(fallback);
            return Path.GetFullPath(fallback);
        }

        // Proves the folder can take a file before the conversion starts.
        static bool Writable(string folder) {
            try {
                Directory.CreateDirectory(folder);
                string probe=Path.Combine(folder,"write-probe-"+Guid.NewGuid().ToString("N"));
                File.WriteAllText(probe,"x");
                File.Delete(probe);
                return true;
            } catch (IOException) {
                return false;
            } catch (UnauthorizedAccessException) {
                return false;
            } catch (ArgumentException) {
                return false;
            }
        }

        static int RecordCommand(string[] args) {
            string node=null,outDir=null,missions=null;
            bool local=false;
            var positional=new System.Collections.Generic.List<string>();
            for (int i=1;i<args.Length;i++) {
                string name=Name(args[i]);
                if (name=="--node") node=Value(args,ref i,name);
                else if (name=="--out" || name=="--output") outDir=Value(args,ref i,name);
                else if (name=="--missions") missions=Value(args,ref i,name);
                else if (name=="--local") local=true;
                else if (name.Length>0 && name[0]=='-') throw new CliException(Usage,"Unknown option for record: "+name+". Run --help to see the options.");
                else positional.Add(args[i]);
            }
            if (positional.Count<1 || positional.Count>2) throw new CliException(Usage,"Give record a mission folder or a mission PBO. Add --out to choose the output folder.");
            if (positional.Count==2) {
                if (outDir!=null) throw new CliException(Usage,"Give the output folder once, as a path or with --out.");
                outDir=positional[1];
            }
            return Recorder.Run(positional[0],outDir,node,missions,local);
        }

        // replay copies a replay PBO into the missions folder. install-replay is the
        // old name and still works, so an existing script keeps its step.
        static int ReplayCommand(string[] args,bool oldName) {
            if (oldName) Console.Out.WriteLine("install-replay is now replay.");
            string node=null,missions=null;
            var positional=new System.Collections.Generic.List<string>();
            for (int i=1;i<args.Length;i++) {
                string name=Name(args[i]);
                if (name=="--node") node=Value(args,ref i,name);
                else if (name=="--missions") missions=Value(args,ref i,name);
                else if (name.Length>0 && name[0]=='-') throw new CliException(Usage,"Unknown option for replay: "+name+". Run --help to see the options.");
                else positional.Add(args[i]);
            }
            if (positional.Count<1 || positional.Count>2) throw new CliException(Usage,"Give replay a replay PBO. Add a destination folder when you need one.");
            if (positional.Count==2 && missions!=null)
                throw new CliException(Usage,"You named two destinations: "+positional[1]+" (positional) and "+missions+" (--missions). Quote a path that holds a space.");
            string destination=positional.Count==2 ? Path.GetFullPath(positional[1]) : Missions.Find(missions);
            Directory.CreateDirectory(destination);
            // A replay carries its own runtime copy. Say so when that copy is
            // older than this toolkit, then install anyway: the warning never
            // changes the exit code.
            string shipped=HostTools.ProducerText("runtime/replay/version.sqf");
            string warning=shipped==null
                ? "Cannot read runtime/replay/version.sqf from this toolkit, so the runtime revision of this replay is not checked."
                : RuntimeRevision.Warning(RuntimeRevision.Read(shipped),EmbeddedRuntime(positional[0],node));
            if (warning!=null) Console.Error.WriteLine(warning);
            int code=Packer.Run("install",positional[0],destination,node);
            if (code==CliException.Success) {
                Console.Out.WriteLine("Replay folder: "+destination);
                Console.Out.WriteLine("Enable @DrewskiReplayMod in the Arma 3 Launcher with the mod preset from the round. Then open Singleplayer > Scenarios.");
            }
            return code;
        }

        // The revision a replay PBO carries. The packer is the only PBO reader,
        // so the script states it. Any failure yields empty: install reports
        // the real fault.
        static string EmbeddedRuntime(string pbo,string node) {
            if (!File.Exists(pbo)) return String.Empty;
            try {
                int exitCode;
                string output=HostTools.Capture(HostTools.Node(node),
                    new string[]{HostTools.Scripts("mission-files.cjs"),"revision",Path.GetFullPath(pbo)},out exitCode);
                return exitCode==0 ? output.Trim() : String.Empty;
            } catch (CliException) { return String.Empty; }
        }

        static int PackCommand(string[] args,string mode) {
            string node=null;
            var positional=new System.Collections.Generic.List<string>();
            for (int i=1;i<args.Length;i++) {
                string name=Name(args[i]);
                if (name=="--node") node=Value(args,ref i,name);
                else if (name.Length>0 && name[0]=='-') throw new CliException(Usage,"Unknown option for "+mode+": "+name+". Run --help to see the options.");
                else positional.Add(args[i]);
            }
            if (positional.Count!=2) throw new CliException(Usage,"Give "+mode+" a mission folder and a destination.");
            return Packer.Run(mode,positional[0],positional[1],node);
        }

        // Accepts "--name value" and "--name=value".
        internal static string Name(string argument) {
            int equal=argument.IndexOf('=');
            return equal>0 ? argument.Substring(0,equal) : argument;
        }

        internal static string Value(string[] args,ref int i,string name) {
            string argument=args[i];
            int equal=argument.IndexOf('=');
            if (equal>0) return argument.Substring(equal+1);
            if (i+1>=args.Length) throw new CliException(Usage,"Add a value for "+name+".");
            return args[++i];
        }

        internal static int Session(string[] args,ref int i,string name) {
            string text=Value(args,ref i,name);
            int session;
            if (!Int32.TryParse(text,NumberStyles.None,CultureInfo.InvariantCulture,out session) || session<0 || session>65535)
                throw new CliException(Usage,"Give --session a number from 0 to 65535.");
            return session;
        }

        internal static string ToolVersion() {
            Assembly assembly=Assembly.GetEntryAssembly();
            if (assembly==null) return "unknown";
            object[] attributes=assembly.GetCustomAttributes(typeof(AssemblyInformationalVersionAttribute),false);
            if (attributes.Length>0 && attributes[0] is AssemblyInformationalVersionAttribute)
                return ((AssemblyInformationalVersionAttribute)attributes[0]).InformationalVersion;
            System.Version version=assembly.GetName().Version;
            return version==null ? "unknown" : version.ToString();
        }
    }
}
