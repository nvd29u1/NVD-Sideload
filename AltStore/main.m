//
//  main.m
//  NVD Sideload build 35: diem vao tuy bien de cang LiveContainer.
//
//  - Co app khach duoc chon (UserDefaults "selected" khac "ui"):
//    nap LiveContainerShared.framework va goi LiveContainerMain,
//    app khach chay thay giao dien NVD trong cung tien trinh.
//  - Khong co: khoi dong NVD Sideload nhu cu qua UIApplicationMain
//    voi AppDelegate cua NVD (da bo @UIApplicationMain o AppDelegate.swift).
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <limits.h>

static void *lcSharedHandle = NULL;

static int NVDContainerMain(int argc, char *argv[], char *envp[])
{
    // Nap thu vien preload neu co (co che goc cua LiveContainer).
    const char *home = getenv("HOME");
    if (home) {
        char path[PATH_MAX];
        snprintf(path, sizeof(path), "%s/Library/preloadLibraries.txt", home);
        FILE *file = fopen(path, "r");
        if (file) {
            char line[PATH_MAX];
            while (fgets(line, sizeof(line), file)) {
                size_t len = strlen(line);
                if (len > 0 && line[len - 1] == '\n') {
                    line[len - 1] = '\0';
                }
                dlopen(line, RTLD_LAZY | RTLD_GLOBAL);
            }
            fclose(file);
            remove(path);
        }
    }

    lcSharedHandle = dlopen("@executable_path/Frameworks/LiveContainerShared.framework/LiveContainerShared",
                            RTLD_LAZY | RTLD_GLOBAL);
    if (!lcSharedHandle) {
        NSLog(@"[NVDContainer] Khong nap duoc LiveContainerShared: %s", dlerror());
        return 1;
    }
    int (*lcMain)(int, char **, char **) = dlsym(lcSharedHandle, "LiveContainerMain");
    if (!lcMain) {
        NSLog(@"[NVDContainer] Khong tim thay LiveContainerMain: %s", dlerror());
        return 1;
    }
    __attribute__((musttail)) return lcMain(argc, argv, envp);
}

int main(int argc, char *argv[], char *envp[])
{
    BOOL hasGuestApp = NO;
    @autoreleasepool {
        NSString *selected = [NSUserDefaults.standardUserDefaults stringForKey:@"selected"];
        hasGuestApp = selected.length > 0 && ![selected isEqualToString:@"ui"];
    }
    if (hasGuestApp) {
        __attribute__((musttail)) return NVDContainerMain(argc, argv, envp);
    }
    // Build 38: tien trinh giao dien NVD khong chay LiveContainerMain
    // nen LC_HOME_PATH chua duoc dat; duong da nhiem doc bien nay de tim
    // app khach, thieu la bundle nil roi addObject:nil vang app.
    const char *homePath = getenv("HOME");
    if (homePath) {
        setenv("LC_HOME_PATH", homePath, 0);
    }
    @autoreleasepool {
        // Ten lop delegate Swift: module cua app + AppDelegate.
        NSString *delegateClassName = [NSString stringWithFormat:@"%@.AppDelegate",
                                       NSBundle.mainBundle.infoDictionary[@"CFBundleExecutable"]];
        return UIApplicationMain(argc, argv, nil, delegateClassName);
    }
}
