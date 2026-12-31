// 只做一件事：重新啟動使用者空間。要 root，所以安裝時設成 setuid root；不收任何參數。
#include <unistd.h>
#include <roothide.h>
int main(void){
    if (setgid(0) || setuid(0)) return 1;
    char *const argv[] = { "launchctl", "reboot", "userspace", NULL };
    char *const env[] = { NULL };
    execve(jbroot("/usr/bin/launchctl"), argv, env);
    return 2;
}
