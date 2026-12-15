package com.amin.t8300control;

interface IUserService {
    // Transaction code reserved by Shizuku for destroy.
    void destroy() = 16777114;

    // Runs `sh -c command`; returns JSON {"code":int,"out":string,"err":string}.
    String exec(String command) = 1;

    // Writes module files into /data/local/tmp/t8300_suite_ax. Returns "UPDATED" or "SAME".
    String install(String daemon, String config, String boot, String uninstall) = 2;
}
