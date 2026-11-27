using System;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Runtime.InteropServices;
using System.ServiceProcess;
using System.Threading;

[assembly: AssemblyTitle("On-PC Agent Service")]
[assembly: AssemblyDescription("Serviço de Monitoramento de Rede e Hardware On-PC")]
[assembly: AssemblyConfiguration("")]
[assembly: AssemblyCompany("On-PC Monitor")]
[assembly: AssemblyProduct("On-PC Network Monitor")]
[assembly: AssemblyCopyright("Copyright © 2026")]
[assembly: AssemblyTrademark("")]
[assembly: AssemblyCulture("")]
[assembly: ComVisible(false)]
[assembly: Guid("e6d8a342-9f37-4d6b-9c7a-115f02bc4501")]
[assembly: AssemblyVersion("2.1.0.0")]
[assembly: AssemblyFileVersion("2.1.0.0")]

public class OnPcAgentService : ServiceBase
{
    private Process _process;
    private bool _stopping;

    public OnPcAgentService()
    {
        this.ServiceName = "OnPcAgent";
    }

    protected override void OnStart(string[] args)
    {
        _stopping = false;
        Thread t = new Thread(new ThreadStart(WorkerLoop));
        t.IsBackground = true;
        t.Start();
    }

    protected override void OnStop()
    {
        _stopping = true;
        try 
        { 
            if (_process != null && !_process.HasExited) 
            {
                _process.Kill(); 
            }
        } 
        catch { }
    }

    private void WorkerLoop()
    {
        while (!_stopping)
        {
            try
            {
                string psScript = @"C:\OnPcAgent\agent.ps1";
                if (File.Exists(@"C:\OnPcAgent\agent-win7.ps1"))
                {
                    psScript = @"C:\OnPcAgent\agent-win7.ps1";
                }

                if (File.Exists(psScript))
                {
                    ProcessStartInfo psi = new ProcessStartInfo();
                    psi.FileName = "powershell.exe";
                    psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File \"" + psScript + "\"";
                    psi.CreateNoWindow = true;
                    psi.UseShellExecute = false;
                    psi.WindowStyle = ProcessWindowStyle.Hidden;
                    
                    _process = Process.Start(psi);
                    _process.WaitForExit();
                }
            }
            catch { }
            if (!_stopping) Thread.Sleep(5000);
        }
    }

    public static void Main(string[] args)
    {
        if (Environment.UserInteractive)
        {
            OnPcAgentService svc = new OnPcAgentService();
            svc.OnStart(args);
            Thread.Sleep(Timeout.Infinite);
        }
        else
        {
            ServiceBase.Run(new ServiceBase[] { new OnPcAgentService() });
        }
    }
}
