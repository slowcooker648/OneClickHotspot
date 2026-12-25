using System;
using System.Runtime.CompilerServices;
using System.Threading;

// xUnit runs tests on the thread pool, which keeps one thread per core ready and adds more only
// slowly. Tests that block threads on purpose used up all four on GitHub's runners, so the timers
// and replies that other tests wait for came seconds late, and those tests sometimes failed.
static class SpareThreads
{
    [ModuleInitializer]
    internal static void Start()
    {
        ThreadPool.GetMinThreads(out int workers, out int completion);
        ThreadPool.SetMinThreads(Math.Max(workers, 32), completion);
    }
}

namespace System.Runtime.CompilerServices
{
    // .NET Framework doesn't have it. The compiler only needs one by this name.
    [AttributeUsage(AttributeTargets.Method)]
    sealed class ModuleInitializerAttribute : Attribute { }
}
