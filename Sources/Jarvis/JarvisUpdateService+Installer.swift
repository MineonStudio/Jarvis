import Foundation

extension JarvisUpdateService {
    func makeInstallerScript(
        at scriptURL: URL,
        currentAppURL: URL,
        newAppURL: URL,
        temporaryDirectory: URL,
        parentProcessID: Int32
    ) throws {
        let backupURL = currentAppURL.deletingLastPathComponent()
            .appendingPathComponent("Jarvis.app.update-backup-\(UUID().uuidString)")
        let script = """
        #!/bin/zsh
        set -u
        log_file=\(shellQuote(Self.updateLogURL.path))
        /bin/mkdir -p "$(/usr/bin/dirname "$log_file")" 2>/dev/null || true
        exec >> "$log_file" 2>&1
        log() {
            echo "[$(/bin/date '+%Y-%m-%d %H:%M:%S')] $*"
        }

        old_app=\(shellQuote(currentAppURL.path))
        new_app=\(shellQuote(newAppURL.path))
        backup_app=\(shellQuote(backupURL.path))
        temp_dir=\(shellQuote(temporaryDirectory.path))
        parent_pid=\(parentProcessID)

        \(Self.installationTransaction)
        """
        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o700],
            ofItemAtPath: scriptURL.path
        )
    }

    private func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// Keep replacement and rollback in a single script with a shared environment.
    private static let installationTransaction = """
    log "开始安装更新：$new_app -> $old_app"
    log "当前进程 PID：$parent_pid"

    is_app_running() {
        local target="$1"
        /bin/ps -axo pid=,command= \\
            | /usr/bin/grep -F "$target/Contents/MacOS/Jarvis" \\
            | /usr/bin/grep -v -F "/usr/bin/grep" >/dev/null 2>&1
    }

    launch_and_verify() {
        local target="$1"
        local attempt
        local tick
        for attempt in 1 2 3; do
            log "启动应用（第 $attempt 次）：$target"
            if ! /usr/bin/open -na "$target"; then
                log "open 启动命令失败"
            fi
            for tick in {1..40}; do
                if is_app_running "$target"; then
                    log "检测到新进程已启动"
                    return 0
                fi
                /bin/sleep 0.25
            done
            log "等待应用进程超时"
        done
        return 1
    }

    refresh_launch_services() {
        local target="$1"
        local lsregister="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
        if [[ -x "$lsregister" ]]; then
            "$lsregister" -u "$target" >/dev/null 2>&1 || true
            "$lsregister" -f "$target" >/dev/null 2>&1 || log "刷新 LaunchServices 图标注册失败"
        fi
    }

    cleanup_user_owned() {
        /bin/rm -rf "$backup_app" "$temp_dir"
    }

    restore_user_owned() {
        log "回滚到旧版本"
        /bin/rm -rf "$old_app"
        /bin/mv "$backup_app" "$old_app"
    }

    cleanup_with_authorization() {
        /usr/bin/osascript - "$backup_app" "$temp_dir" <<'APPLESCRIPT'
    on run argv
        set backupApp to item 1 of argv
        set tempDir to item 2 of argv
        set command to "/bin/rm -rf " & quoted form of backupApp & " " & quoted form of tempDir
        do shell script command with administrator privileges
    end run
    APPLESCRIPT
    }

    restore_with_authorization() {
        /usr/bin/osascript - "$old_app" "$backup_app" <<'APPLESCRIPT'
    on run argv
        set oldApp to item 1 of argv
        set backupApp to item 2 of argv
        set command to "/bin/rm -rf " & quoted form of oldApp & " && /bin/mv " & quoted form of backupApp & " " & quoted form of oldApp
        do shell script command with administrator privileges
    end run
    APPLESCRIPT
    }

    replace_without_authorization() {
        if ! /bin/mv "$old_app" "$backup_app"; then
            log "普通权限移动旧应用失败"
            return 1
        fi
        log "旧应用已暂存为备份"

        if ! /usr/bin/ditto "$new_app" "$old_app"; then
            log "普通权限复制新应用失败"
            restore_user_owned
            return 1
        fi
        log "新应用已替换到原路径"
        refresh_launch_services "$old_app"

        if launch_and_verify "$old_app"; then
            cleanup_user_owned
            log "更新成功"
            exit 0
        fi

        log "新应用启动失败，执行回滚"
        restore_user_owned
        launch_and_verify "$old_app" || log "旧版本恢复后启动也失败"
        /bin/rm -rf "$temp_dir"
        exit 1
    }

    replace_with_authorization() {
        log "请求系统管理员授权替换应用"
        if ! /usr/bin/osascript - "$old_app" "$new_app" "$backup_app" <<'APPLESCRIPT'
    on run argv
        set oldApp to item 1 of argv
        set newApp to item 2 of argv
        set backupApp to item 3 of argv
        set command to "/bin/mv " & quoted form of oldApp & " " & quoted form of backupApp & " && if /usr/bin/ditto " & quoted form of newApp & " " & quoted form of oldApp & "; then exit 0; else /bin/rm -rf " & quoted form of oldApp & " && /bin/mv " & quoted form of backupApp & " " & quoted form of oldApp & "; exit 1; end if"
        do shell script command with administrator privileges
    end run
    APPLESCRIPT
        then
            log "管理员授权失败或用户取消"
            launch_and_verify "$old_app" || log "授权取消后旧版本启动失败"
            /bin/rm -rf "$temp_dir"
            exit 1
        fi
        log "管理员权限替换完成"
        refresh_launch_services "$old_app"

        if launch_and_verify "$old_app"; then
            cleanup_with_authorization || log "清理备份文件失败：$backup_app"
            log "更新成功"
            exit 0
        fi

        log "新应用启动失败，执行管理员回滚"
        if restore_with_authorization; then
            launch_and_verify "$old_app" || log "旧版本恢复后启动也失败"
        else
            log "管理员回滚失败：$backup_app"
        fi
        /bin/rm -rf "$temp_dir"
        exit 1
    }

    log "等待用户已批准退出的应用结束"
    while /bin/ps -p "$parent_pid" -o command= 2>/dev/null \\
        | /usr/bin/grep -F "$old_app/Contents/MacOS/Jarvis" >/dev/null 2>&1; do
        /bin/sleep 0.1
    done
    log "应用进程已结束，开始替换"

    abort_install() {
        log "$1，保留旧版本并重新启动"
        /usr/bin/open -na "$old_app" || log "旧版本重新启动失败"
        /bin/rm -rf "$temp_dir"
        exit 1
    }
    requirement=$(/usr/bin/codesign -d -r- "$old_app" 2>&1) || abort_install "无法读取当前代码身份"
    requirement=$(print -r -- "$requirement" | /usr/bin/sed -n 's/^designated => //p')
    if [[ -n "$requirement" ]] && /usr/bin/codesign --verify --deep --strict -R "=$requirement" "$new_app" >/dev/null 2>&1; then
        log "新应用签名校验通过"
    else
        log "新应用签名校验失败，保留旧版本并重新启动"
        /usr/bin/open -na "$old_app" || log "旧版本重新启动失败"
        /bin/rm -rf "$temp_dir"
        exit 1
    fi

    # 发布包没有开发者 ID 签名，留着 quarantine 会被 Gatekeeper 挡住启动，
    # 所以只在签名校验通过之后才摘。
    if /usr/bin/xattr -p com.apple.quarantine "$new_app" >/dev/null 2>&1; then
        /usr/bin/xattr -dr com.apple.quarantine "$new_app" || abort_install "无法移除更新包隔离标记"
    fi

    if replace_without_authorization; then
        exit 0
    fi
    replace_with_authorization
    """
}
