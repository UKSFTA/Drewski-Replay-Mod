using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Reflection;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;

namespace Bellum.Cli {
    // Installs the recorder into an Eden mission without PowerShell: the payload
    // is embedded in the tool and written with the same refusals, the same backup
    // folder and the same atomic write that recorder/Install-Recorder.ps1 uses.
    internal static class Recorder {
        const string ResourcePrefix="payload/";
        const string PayloadFile="upgrade-hashes.json";
        static readonly string[] Rules=new string[]{"BAR_fnc_receive","BAR_fnc_deliveryAck"};
        static readonly int[] Targets=new int[]{2,1};
        static readonly Regex HookPattern=new Regex("(?im)\\b(?:execVM|preprocessFileLineNumbers)\\s+[\"']bellum[\\\\/]init\\.sqf[\"']");
        static readonly Regex Ignored=new Regex("(?ms)/\\*.*?\\*/|//[^\\r\\n]*|\"(?:[^\"]|\"\")*\"|'(?:[^']|'')*'");
        const string PolicyLine="The mission keeps its remote execution policy. A server with its own allowlist must allow the recorder functions.";

        public static int Run(string mission,string destination,string node,string missions,bool local) {
            string full=Path.GetFullPath(mission);
            if (File.Exists(full) && IsPacked(full)) return RunPacked(full,destination,node,missions,local);
            // Resolve the packer first, so a missing Node.js fails before the
            // mission is changed.
            string executable=HostTools.Node(node);
            string script=HostTools.Scripts("mission-files.cjs");
            string root=Root(mission);
            // The default target is fixed before the recorder is written, so a
            // collision fails without changing the mission.
            string target=destination==null || destination.Length==0
                ? FolderTarget(root)
                : Path.GetFullPath(destination);
            string payload=Extract();
            try {
                Install(root,payload,null);
            } finally {
                Delete(payload);
            }
            if (HostTools.Run(executable,new string[]{script,"record",root,target})!=0)
                throw new CliException(CliException.Failure,"The recorder is installed, but the mission did not pack. Correct the cause above and run record again.");
            string pbo=Path.Combine(target,Path.GetFileName(root)+".pbo");
            if (!File.Exists(pbo))
                throw new CliException(CliException.Failure,"The packer wrote no "+pbo+". Do not upload the mission yet.");
            return Publish(pbo,missions,local);
        }

        // A packed mission is unpacked with the same reader that install-replay
        // validates, so record can add the payload to a PBO without a second
        // parser. mission.sqm is binarized and never read or rewritten.
        static int RunPacked(string file,string destination,string node,string missions,bool local) {
            string executable=HostTools.Node(node);
            string script=HostTools.Scripts("mission-files.cjs");
            string name=Path.GetFileNameWithoutExtension(file);
            // A repack keeps the original name, so it cannot sit beside the input.
            string target=destination==null || destination.Length==0
                ? Path.Combine(Path.GetDirectoryName(file),"recorded")
                : Path.GetFullPath(destination);
            string area=Path.Combine(Path.GetTempPath(),"DrewskiReplay-Packed-"+Guid.NewGuid().ToString("N"));
            string root=Path.Combine(area,name);
            string payload=null;
            try {
                Directory.CreateDirectory(area);
                if (HostTools.Run(executable,new string[]{script,"expand",file,root})!=0)
                    throw new CliException(CliException.Failure,"This file is not a readable mission PBO. Nothing was changed.");
                if (!Directory.Exists(root) || Existing(root,"mission.sqm")==null)
                    throw new CliException(CliException.Failure,"This mission PBO has no mission.sqm member. Pack the mission in Eden and run record again.");
                payload=Extract();
                RefuseDifferent(root,payload);
                string backupBase=Path.Combine(Path.Combine(target,".drewski-replay-backups"),name);
                Install(root,payload,backupBase);
                if (HostTools.Run(executable,new string[]{script,"record",root,target})!=0)
                    throw new CliException(CliException.Failure,"The recorder is installed, but the mission did not pack. Correct the cause above and run record again.");
                string pbo=Path.Combine(target,name+".pbo");
                if (!File.Exists(pbo))
                    throw new CliException(CliException.Failure,"The packer wrote no "+pbo+". Do not upload the mission yet.");
                return Publish(pbo,missions,local);
            } finally {
                if (payload!=null) Delete(payload);
                DeleteArea(area);
            }
        }

        // Content wins over the name: a PBO ends with a zero byte and the SHA-1
        // of everything before it, so a file renamed away from .pbo still routes
        // to the packed path.
        static bool IsPacked(string file) {
            if (file.EndsWith(".pbo",StringComparison.OrdinalIgnoreCase)) return true;
            try {
                using (FileStream stream=File.OpenRead(file)) {
                    if (stream.Length<21) return false;
                    stream.Seek(-21,SeekOrigin.End);
                    var trailer=new byte[21];
                    int read=0;
                    while (read<trailer.Length) {
                        int count=stream.Read(trailer,read,trailer.Length-read);
                        if (count<=0) return false;
                        read+=count;
                    }
                    if (trailer[0]!=0) return false;
                    stream.Seek(0,SeekOrigin.Begin);
                    using (SHA1 sha=SHA1.Create()) {
                        var buffer=new byte[65536];
                        long remaining=stream.Length-trailer.Length;
                        while (remaining>0) {
                            int count=stream.Read(buffer,0,(int)Math.Min(buffer.Length,remaining));
                            if (count<=0) return false;
                            sha.TransformBlock(buffer,0,count,null,0);
                            remaining-=count;
                        }
                        sha.TransformFinalBlock(new byte[0],0,0);
                        byte[] hash=sha.Hash;
                        for (int i=0;i<20;i++) if (hash[i]!=trailer[i+1]) return false;
                    }
                    return true;
                }
            } catch (IOException) {
                return false;
            }
        }

        // A PBO that already carries recorder files from another build is
        // refused, never merged.
        static void RefuseDifferent(string root,string payload) {
            Dictionary<string,List<string>> known=Known(payload);
            string folder=Subdirectory(root,"bellum");
            foreach (string file in Directory.GetFiles(Path.Combine(payload,"bellum"))) {
                string name=Path.GetFileName(file);
                string target=Target(folder,name);
                if (!File.Exists(target)) continue;
                string installed=Digest(File.ReadAllBytes(target));
                if (String.Equals(installed,Digest(File.ReadAllBytes(file)),StringComparison.Ordinal)) continue;
                if (Prior(known,name,installed)) continue;
                throw new CliException(CliException.Failure,"This mission PBO carries a different bellum payload: bellum\\"+name+". Unpack it, reconcile the recorder files, and pack it again.");
            }
        }

        // Both destinations are printed. --local copies the packed mission into
        // the client scenarios folder and prints that path.
        static int Publish(string pbo,string missions,bool local) {
            string full=Path.GetFullPath(pbo);
            Console.Out.WriteLine("Server mission file: "+full);
            if (local) {
                string client=Missions.Find(missions);
                Console.Out.WriteLine("Client missions folder: "+client);
                CopyLocal(full,client);
            } else {
                string client=null;
                try { client=Missions.Find(missions); } catch (CliException) { client=null; }
                Console.Out.WriteLine(client!=null
                    ? "Client missions folder: "+client
                    : "Client missions folder: not found on this machine. Use --local with --missions <folder>, or copy the mission PBO yourself.");
            }
            return CliException.Success;
        }

        static void CopyLocal(string pbo,string missions) {
            string dest=Path.Combine(missions,Path.GetFileName(pbo));
            try {
                File.Copy(pbo,dest,true);
            } catch (Exception error) {
                throw new CliException(CliException.Failure,"The mission did not copy to "+missions+". "+error.Message);
            }
            if (!String.Equals(Digest(File.ReadAllBytes(pbo)),Digest(File.ReadAllBytes(dest)),StringComparison.Ordinal))
                throw new CliException(CliException.Failure,"The local copy differs from the packed mission: "+dest+". Copy the mission again.");
            Console.Out.WriteLine("Copied to the client missions folder: "+dest);
        }

        static void DeleteArea(string area) {
            string owned=Path.GetFullPath(area);
            string temp=Path.GetFullPath(Path.GetTempPath()).TrimEnd(Path.DirectorySeparatorChar,Path.AltDirectorySeparatorChar);
            if (String.Equals(Path.GetDirectoryName(owned),temp,StringComparison.Ordinal) &&
                Regex.IsMatch(Path.GetFileName(owned),"^DrewskiReplay-Packed-[a-f0-9]{32}$"))
                Directory.Delete(owned,true);
        }

        static string Root(string mission) {
            string full=Path.GetFullPath(mission);
            if (File.Exists(full)) {
                if (!String.Equals(Path.GetFileName(full),"mission.sqm",OperatingSystem.IsWindows() ? StringComparison.OrdinalIgnoreCase : StringComparison.Ordinal))
                    throw new CliException(CliException.NotFound,"Choose the unpacked mission folder or its mission.sqm. A packed mission comes from its Eden source.");
                full=Path.GetDirectoryName(full);
            } else if (!Directory.Exists(full)) {
                throw new CliException(CliException.NotFound,"Mission folder not found: "+full+". Choose the unpacked Eden mission folder.");
            }
            if (Existing(full,"mission.sqm")==null)
                throw new CliException(CliException.NotFound,"This folder has no mission.sqm file. Choose the mission folder itself.");
            return Path.GetFullPath(full);
        }

        // The default output folder for an unpacked mission is the folder that
        // holds it, so the packed mission appears beside its Eden source.
        static string Parent(string folder) {
            string full=Path.GetFullPath(folder.TrimEnd(Path.DirectorySeparatorChar,Path.AltDirectorySeparatorChar));
            string parent=Path.GetDirectoryName(full);
            return parent==null || parent.Length==0 ? full : parent;
        }

        // A packed mission beside the Eden folder may be a download the user
        // already has. That file is not ours to replace, so the run moves to
        // recorded. Two occupied targets stop the run before anything changes.
        static string FolderTarget(string root) {
            string parent=Parent(root);
            string name=Path.GetFileName(root.TrimEnd(Path.DirectorySeparatorChar,Path.AltDirectorySeparatorChar))+".pbo";
            string wanted=Path.Combine(parent,name);
            if (!File.Exists(wanted)) return parent;
            string recorded=Path.Combine(parent,"recorded");
            string spare=Path.Combine(recorded,name);
            if (File.Exists(spare))
                throw new CliException(CliException.Failure,"Both default targets exist: "+wanted+" and "+spare+". Add --out <folder> to choose a destination.");
            Console.Out.WriteLine("Default target exists: "+wanted+". Writing to "+spare+" instead.");
            return recorded;
        }

        // Writes the embedded payload into a temporary folder, which the caller
        // removes. The tool needs no source tree and no PowerShell.
        static string Extract() {
            string area=Path.Combine(Path.GetTempPath(),"DrewskiReplay-Payload-"+Guid.NewGuid().ToString("N"));
            string payload=Directory.CreateDirectory(area).FullName;
            Assembly assembly=Assembly.GetEntryAssembly();
            if (assembly==null) assembly=typeof(Recorder).Assembly;
            int files=0;
            bool hashes=false;
            foreach (string name in assembly.GetManifestResourceNames()) {
                string normal=name.Replace('\\','/');
                if (!normal.StartsWith(ResourcePrefix,StringComparison.Ordinal)) continue;
                string relative=normal.Substring(ResourcePrefix.Length);
                if (relative.Length==0) continue;
                string target=Path.Combine(payload,relative.Replace('/',Path.DirectorySeparatorChar));
                Directory.CreateDirectory(Path.GetDirectoryName(target));
                using (Stream input=assembly.GetManifestResourceStream(name))
                using (FileStream output=File.Create(target)) {
                    if (input==null) throw new CliException(CliException.Failure,"The tool cannot read its recorder payload. Build the tool again from the full source tree.");
                    input.CopyTo(output);
                }
                if (String.Equals(relative,PayloadFile,StringComparison.Ordinal)) hashes=true;
                else files++;
            }
            if (files==0 || !hashes)
                throw new CliException(CliException.Failure,"The tool holds no recorder payload. Build it again from the full source tree.");
            return payload;
        }

        static void Delete(string payload) {
            string owned=Path.GetFullPath(payload);
            string temp=Path.GetFullPath(Path.GetTempPath()).TrimEnd(Path.DirectorySeparatorChar,Path.AltDirectorySeparatorChar);
            if (String.Equals(Path.GetDirectoryName(owned),temp,StringComparison.Ordinal) &&
                Regex.IsMatch(Path.GetFileName(owned),"^DrewskiReplay-Payload-[a-f0-9]{32}$"))
                Directory.Delete(owned,true);
        }

        static void Install(string root,string payload,string backupBase) {
            string parent=Path.GetDirectoryName(root.TrimEnd(Path.DirectorySeparatorChar,Path.AltDirectorySeparatorChar));
            if (backupBase==null)
                backupBase=Path.Combine(Path.Combine(parent,".drewski-replay-backups"),Path.GetFileName(root));
            Directory.CreateDirectory(backupBase);
            FileStream guard;
            try {
                guard=new FileStream(Path.Combine(backupBase,"install.lock"),FileMode.OpenOrCreate,FileAccess.ReadWrite,FileShare.None,1,FileOptions.DeleteOnClose);
            } catch (Exception error) {
                throw new CliException(CliException.Failure,"The mission did not lock for installation. Another install may be running. "+error.Message);
            }
            using (guard) {
                List<Change> pending=Collect(root,payload);
                if (pending.Count==0) {
                    Console.Out.WriteLine("Recorder is already installed.");
                    return;
                }
                Apply(root,parent,backupBase,pending);
            }
        }

        static List<Change> Collect(string root,string payload) {
            var pending=new List<Change>();
            Dictionary<string,List<string>> known=Known(payload);
            string folder=Subdirectory(root,"bellum");
            foreach (string file in Directory.GetFiles(Path.Combine(payload,"bellum"))) {
                string name=Path.GetFileName(file);
                byte[] bytes=File.ReadAllBytes(file);
                string target=Target(folder,name);
                string relative="bellum\\"+name;
                byte[] original=File.Exists(target) ? File.ReadAllBytes(target) : null;
                if (original!=null) {
                    string installed=Digest(original);
                    string wanted=Digest(bytes);
                    if (!String.Equals(installed,wanted,StringComparison.Ordinal) && !Prior(known,name,installed))
                        throw new CliException(CliException.Failure,"The mission holds its own "+relative+". Back up that file, reconcile it, then run record again.");
                    if (String.Equals(installed,wanted,StringComparison.Ordinal)) continue;
                }
                pending.Add(new Change(relative,target,bytes,original));
            }
            Hook(root,pending);
            Policy(root,pending);
            return pending;
        }

        // The hook may already be in place, and a commented-out or quoted copy
        // does not count, so only code outside comments and literals matches.
        static void Hook(string root,List<Change> pending) {
            var names=new string[]{"init.sqf","initServer.sqf"};
            var docs=new List<MissionText>();
            var files=new List<string>();
            string primary=null;
            bool present=false;
            foreach (string name in names) {
                string file=Existing(root,name);
                if (file==null) file=Path.Combine(root,name);
                MissionText doc=ReadText(file);
                List<Match> active=CodeMatches(doc.Text,HookPattern);
                if (active.Count>1)
                    throw new CliException(CliException.Failure,"The mission starts the recorder more than once in "+name+". Keep one startup line.");
                if (active.Count==1) present=true;
                if (name=="init.sqf") { primary=file; docs.Add(doc); files.Add(file); }
            }
            if (present) {
                Console.Out.WriteLine("The mission keeps its recorder startup line. That line must run on the server, the clients and the headless clients.");
                return;
            }
            MissionText init=docs[0];
            string text="// Drewski Replay Mod"+init.NewLine+"[] execVM \"bellum\\init.sqf\";"+init.NewLine+init.Text;
            pending.Add(new Change("init.sqf",files[0],init.Encode(text),init.Original));
        }

        // An explicit CfgRemoteExec policy must allow the two recorder routes.
        // When it already does, nothing changes; when it does not, the mission is
        // refused rather than left with a policy that drops the capture.
        static void Policy(string root,List<Change> pending) {
            string file=Existing(root,"description.ext");
            if (file==null) {
                Console.Out.WriteLine(PolicyLine);
                return;
            }
            MissionText doc=ReadText(file);
            string mask=Mask(doc.Text);
            List<ClassRange> policies=FindClasses(mask,"CfgRemoteExec",0,mask.Length);
            if (policies.Count==0) {
                if (Regex.IsMatch(mask,"\\bCfgRemoteExec\\b"))
                    throw new CliException(CliException.Failure,"The mission builds CfgRemoteExec with a macro or an import. Merge bellum\\remoteExec.hpp into its Functions policy, then run record again.");
                Console.Out.WriteLine(PolicyLine);
                return;
            }
            if (policies.Count!=1)
                throw new CliException(CliException.Failure,"The mission has more than one CfgRemoteExec class. Merge the two recorder functions into the active policy, then run record again.");
            ClassRange policy=policies[0];
            List<ClassRange> functions=FindClasses(mask,"Functions",policy.Open+1,policy.Close);
            if (functions.Count>1)
                throw new CliException(CliException.Failure,"The mission has more than one Functions policy. Make the remote execution policy explicit, then run record again.");
            string policyText=mask.Substring(policy.Open+1,policy.Close-policy.Open-1);
            if (Regex.IsMatch(policyText,"(?im)^\\s*#\\s*(if|include|else|endif|define)"))
                throw new CliException(CliException.Failure,"The remote execution policy uses conditional includes. Define both recorder functions in the mission, then run record again.");
            ClassRange scope=functions.Count>0 ? functions[0] : policy;
            if (functions.Count>0) {
                string body=mask.Substring(scope.Open+1,scope.Close-scope.Open-1);
                Match mode=Regex.Match(body,"(?i)\\bmode\\s*=\\s*([^;]+);");
                if (mode.Success) {
                    string value=mode.Groups[1].Value.Trim();
                    if (value!="1" && value!="2")
                        throw new CliException(CliException.Failure,"CfgRemoteExec blocks remote functions or sets the mode with a macro. Set an allowed policy in the mission, then run record again.");
                }
            }
            var missing=new List<string>();
            for (int i=0;i<Rules.Length;i++) {
                List<ClassRange> defs=FindClasses(mask,Rules[i],scope.Open+1,scope.Close);
                if (defs.Count>1) throw new CliException(CliException.Failure,"The mission defines "+Rules[i]+" more than once. Remove one definition, then run record again.");
                if (defs.Count==0) {
                    missing.Add("class "+Rules[i]+" { allowedTargets = "+Targets[i].ToString(CultureInfo.InvariantCulture)+"; jip = 0; };");
                    continue;
                }
                string member=mask.Substring(defs[0].Open+1,defs[0].Close-defs[0].Open-1);
                Match allowed=Regex.Match(member,"(?i)\\ballowedTargets\\s*=\\s*(\\d+)\\s*;");
                if (!allowed.Success || allowed.Groups[1].Value!=Targets[i].ToString(CultureInfo.InvariantCulture))
                    throw new CliException(CliException.Failure,"Set allowedTargets = "+Targets[i].ToString(CultureInfo.InvariantCulture)+" in "+Rules[i]+". The installer left that class unchanged.");
            }
            if (missing.Count==0) return;
            throw new CliException(CliException.Failure,"The mission policy needs these classes: "+String.Join(" and ",missing.ToArray())+". Merge bellum\\remoteExec.hpp into the Functions policy, then run record again.");
        }

        static void Apply(string root,string parent,string backupBase,List<Change> pending) {
            string transaction=DateTime.Now.ToString("yyyyMMdd-HHmmss-fff",CultureInfo.InvariantCulture)+"-"+Guid.NewGuid().ToString("N").Substring(0,8);
            string backup=Path.Combine(backupBase,transaction);
            Directory.CreateDirectory(backup);
            var manifest=new StringBuilder();
            manifest.Append('[');
            for (int i=0;i<pending.Count;i++) {
                Change change=pending[i];
                if (i>0) manifest.Append(',');
                if (change.Original!=null) {
                    string saved=Path.Combine(backup,change.Relative.Replace('\\',Path.DirectorySeparatorChar));
                    Directory.CreateDirectory(Path.GetDirectoryName(saved));
                    File.WriteAllBytes(saved,change.Original);
                }
                manifest.Append("{\"path\":\"").Append(change.Relative.Replace("\\","\\\\"))
                    .Append("\",\"existed\":").Append(change.Original!=null ? "true" : "false")
                    .Append(",\"installedHash\":\"").Append(Digest(change.Bytes)).Append("\"}");
            }
            manifest.Append(']');
            File.WriteAllText(Path.Combine(backup,"install-manifest.json"),manifest.ToString());
            var applied=new List<Change>();
            try {
                foreach (Change change in pending) {
                    bool exists=File.Exists(change.File);
                    if (exists!=(change.Original!=null) || (exists && !String.Equals(Digest(File.ReadAllBytes(change.File)),Digest(change.Original),StringComparison.Ordinal)))
                        throw new CliException(CliException.Failure,"The file changed during installation: "+change.Relative+". Close other editors and run record again.");
                    WriteAtomic(change.File,change.Bytes);
                    applied.Add(change);
                    if (!String.Equals(Digest(File.ReadAllBytes(change.File)),Digest(change.Bytes),StringComparison.Ordinal))
                        throw new CliException(CliException.Failure,"The write check failed: "+change.Relative+". Restore the backup and run record again.");
                }
            } catch (CliException failure) {
                var errors=new List<string>();
                for (int i=applied.Count-1;i>=0;i--) {
                    Change change=applied[i];
                    try {
                        if (change.Original==null) File.Delete(change.File);
                        else WriteAtomic(change.File,change.Original);
                    } catch (Exception error) {
                        errors.Add(error.Message);
                    }
                }
                if (errors.Count>0)
                    throw new CliException(CliException.Failure,failure.Message+" Rollback needs attention. Backups: "+backup+". "+String.Join(" ",errors.ToArray()));
                throw new CliException(CliException.Failure,failure.Message+" Original mission files restored. Backups: "+backup);
            }
            Console.Out.WriteLine("Installed the recorder. Files verified: "+applied.Count.ToString(CultureInfo.InvariantCulture)+".");
            Console.Out.WriteLine("Backup: "+backup);
        }

        static void WriteAtomic(string file,byte[] bytes) {
            Directory.CreateDirectory(Path.GetDirectoryName(file));
            string temp=file+".new-"+Guid.NewGuid().ToString("N");
            try {
                File.WriteAllBytes(temp,bytes);
                if (File.Exists(file)) File.Replace(temp,file,null);
                else File.Move(temp,file);
            } finally {
                if (File.Exists(temp)) File.Delete(temp);
            }
        }

        static Dictionary<string,List<string>> Known(string payload) {
            var known=new Dictionary<string,List<string>>(StringComparer.OrdinalIgnoreCase);
            string file=Path.Combine(payload,PayloadFile);
            if (!File.Exists(file)) return known;
            string text=File.ReadAllText(file);
            foreach (Match entry in Regex.Matches(text,"\"([^\"]+)\"\\s*:\\s*\\[([^\\]]*)\\]")) {
                var hashes=new List<string>();
                foreach (Match hash in Regex.Matches(entry.Groups[2].Value,"\"([0-9a-fA-F]{64})\""))
                    hashes.Add(hash.Groups[1].Value.ToLowerInvariant());
                known[entry.Groups[1].Value]=hashes;
            }
            return known;
        }

        static bool Prior(Dictionary<string,List<string>> known,string name,string digest) {
            List<string> hashes;
            return known.TryGetValue(name,out hashes) && hashes.Contains(digest);
        }

        static string Digest(byte[] bytes) {
            using (SHA256 sha=SHA256.Create()) {
                byte[] hash=sha.ComputeHash(bytes);
                var text=new StringBuilder(hash.Length*2);
                foreach (byte value in hash) text.Append(value.ToString("x2",CultureInfo.InvariantCulture));
                return text.ToString();
            }
        }

        static MissionText ReadText(string path) {
            Encoding encoding=new UTF8Encoding(false,true);
            byte[] bom=new byte[0];
            byte[] original=null;
            string text=String.Empty;
            if (File.Exists(path)) {
                original=File.ReadAllBytes(path);
                foreach (Encoding candidate in new Encoding[]{Encoding.UTF32,Encoding.Unicode,Encoding.BigEndianUnicode,Encoding.UTF8}) {
                    byte[] prefix=candidate.GetPreamble();
                    if (original.Length<prefix.Length || prefix.Length==0) continue;
                    bool same=true;
                    for (int i=0;i<prefix.Length;i++) if (original[i]!=prefix[i]) { same=false; break; }
                    if (!same) continue;
                    encoding=candidate;
                    bom=prefix;
                    break;
                }
                try {
                    text=encoding.GetString(original,bom.Length,original.Length-bom.Length);
                } catch (DecoderFallbackException) {
                    throw new CliException(CliException.Failure,"The tool cannot read the text encoding in "+path+". Save the file as UTF-8, then run record again.");
                }
            }
            string newLine=text.IndexOf((char)10)>=0 && text.IndexOf((char)13)<0 ? "\n" : Environment.NewLine;
            return new MissionText(text,encoding,bom,original,newLine);
        }

        // Comments and literals become same-length spaces, so a directive inside
        // them cannot be mistaken for a live statement.
        static string Mask(string text) {
            return Ignored.Replace(text,delegate(Match match) {
                return Regex.Replace(match.Value,"[^\\r\\n]"," ");
            });
        }

        static List<Match> CodeMatches(string text,Regex pattern) {
            string mask=Mask(text);
            var found=new List<Match>();
            foreach (Match match in pattern.Matches(text)) {
                int offset=match.Index;
                while (offset<match.Index+match.Length && Char.IsWhiteSpace(text[offset])) offset++;
                if (offset<mask.Length && mask[offset]==text[offset]) found.Add(match);
            }
            return found;
        }

        static List<ClassRange> FindClasses(string mask,string name,int first,int last) {
            var found=new List<ClassRange>();
            if (last<=first) return found;
            string part=mask.Substring(first,last-first);
            var pattern=new Regex("(?i)\\bclass\\s+"+Regex.Escape(name)+"\\s*(?::[^{};]+)?\\{");
            foreach (Match match in pattern.Matches(part)) {
                string prefix=part.Substring(0,match.Index);
                if (Count(prefix,'{')!=Count(prefix,'}')) continue;
                int open=first+match.Index+match.Length-1;
                int depth=1;
                int close=open+1;
                while (close<last) {
                    if (mask[close]=='{') depth++;
                    if (mask[close]=='}') {
                        depth--;
                        if (depth==0) break;
                    }
                    close++;
                }
                if (close>=last)
                    throw new CliException(CliException.Failure,"The mission configuration has an unbalanced "+name+" class. Restore the file from the backup.");
                found.Add(new ClassRange(open,close));
            }
            return found;
        }

        static int Count(string text,char value) {
            int count=0;
            foreach (char current in text) if (current==value) count++;
            return count;
        }

        static string Existing(string directory,string name) {
            StringComparison comparison=OperatingSystem.IsWindows() ? StringComparison.OrdinalIgnoreCase : StringComparison.Ordinal;
            string exact=Path.Combine(directory,name);
            if (File.Exists(exact)) return exact;
            if (!Directory.Exists(directory)) return null;
            foreach (string file in Directory.GetFiles(directory))
                if (String.Equals(Path.GetFileName(file),name,comparison)) return file;
            return null;
        }

        static string Subdirectory(string root,string name) {
            string exact=Path.Combine(root,name);
            if (Directory.Exists(exact) || !OperatingSystem.IsWindows()) return exact;
            foreach (string child in Directory.GetDirectories(root))
                if (String.Equals(Path.GetFileName(child),name,StringComparison.OrdinalIgnoreCase)) return child;
            return exact;
        }

        static string Target(string folder,string name) {
            string existing=Existing(folder,name);
            return existing!=null ? existing : Path.Combine(folder,name);
        }

        sealed class Change {
            public readonly string Relative;
            public readonly string File;
            public readonly byte[] Bytes;
            public readonly byte[] Original;
            public Change(string relative,string file,byte[] bytes,byte[] original) {
                Relative=relative;
                File=file;
                Bytes=bytes;
                Original=original;
            }
        }

        sealed class ClassRange {
            public readonly int Open;
            public readonly int Close;
            public ClassRange(int open,int close) { Open=open; Close=close; }
        }

        sealed class MissionText {
            public readonly string Text;
            public readonly Encoding Encoding;
            public readonly byte[] Bom;
            public readonly byte[] Original;
            public readonly string NewLine;
            public MissionText(string text,Encoding encoding,byte[] bom,byte[] original,string newLine) {
                Text=text;
                Encoding=encoding;
                Bom=bom;
                Original=original;
                NewLine=newLine;
            }
            public byte[] Encode(string text) {
                byte[] body=Encoding.GetBytes(text);
                var bytes=new byte[Bom.Length+body.Length];
                Array.Copy(Bom,bytes,Bom.Length);
                Array.Copy(body,0,bytes,Bom.Length,body.Length);
                return bytes;
            }
        }
    }
}
