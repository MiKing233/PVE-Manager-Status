#!/bin/bash
# pve-manager-status.sh

SCRIPT_VERSION="v0.7.0"

echo -e "\n🛠️ \033[1;33;41mPVE-Manager-Status ${SCRIPT_VERSION} by MiKing233\033[0m"

echo -e "为你的 ProxmoxVE 节点概要页面添加扩展的硬件监控信息"
echo -e "OpenSource on GitHub (https://github.com/MiKing233/PVE-Manager-Status)\n"

# 先决条件执行判断
# 执行用户判断, 必须为 root 用户执行
if [ "$(id -u)" -ne 0 ]; then
    echo -e "⛔ 请以 root 身份运行此脚本!"
    echo && exit 1
fi

# 执行环境判断, 必须为 Debian 发行版且存在 ProxmoxVE 环境
if ! command -v pveversion &> /dev/null; then
    if [ -f /etc/os-release ]; then
        . /etc/os-release
        if [[ "$ID" != "debian" && "$ID_LIKE" != *"debian"* ]]; then
            echo -e "⛔ 检测到当前系统非 Debian 发行版, 终止执行!"
            echo && exit 1
        fi
    fi
    echo -e "⛔ 未检测到 ProxmoxVE 环境, 终止执行!"
    echo && exit 1
fi

# 脚本执行前确认
read -p "确认执行吗? [y/N]:" para
[[ "$para" =~ ^[Yy]$ ]] || { [[ "$para" =~ ^[Nn]$ ]] && echo -e "\n🚫 操作取消, 未执行任何操作!\n" && exit 0; echo -e "\n⚠️ 无效输入, 未执行任何操作!\n"; exit 1; }

nodes="/usr/share/perl5/PVE/API2/Nodes.pm"
pvemanagerlib="/usr/share/pve-manager/js/pvemanagerlib.js"
pve_i18n_CN="/usr/share/pve-i18n/pve-lang-zh_CN.js"
pvever=$(pveversion | awk -F"/" '{print $2}')
pve_major_ver=$(echo "$pvever" | cut -d'.' -f1)

echo -e "\n⚙️ 当前 Proxmox VE 版本: $pvever"

####################   配置文件备份步骤   ####################

echo -e "\n💾 正在备份原文件:"

delete_old_backups() {
    local pattern="$1"
    local description="$2"

    shopt -s nullglob
    local files=($pattern)
    shopt -u nullglob

    if [ ${#files[@]} -gt 0 ]; then
        for file in "${files[@]}"; do
            echo "旧备份清理: $file ♻️"
        done
        rm -f "${files[@]}"
    else
        echo "没有发现任何旧备份文件! ♻️"
    fi
}
echo -e "清理旧的备份文件..."
delete_old_backups "${nodes}.*.bak" "nodes"
delete_old_backups "${pvemanagerlib}.*.bak" "pvemanagerlib"
delete_old_backups "${pve_i18n_CN}.*.bak" "pve_i18n_CN"

echo -e "备份当前将要被修改的文件..."

cp "$nodes" "${nodes}.${pvever}.bak" || {
    echo "⛔ 备份失败: $nodes"
    exit 1
}
echo "新备份生成: ${nodes}.${pvever}.bak ✅"

cp "$pvemanagerlib" "${pvemanagerlib}.${pvever}.bak" || {
    echo "⛔ 备份失败: $pvemanagerlib"
    exit 1
}
echo "新备份生成: ${pvemanagerlib}.${pvever}.bak ✅"

cp "$pve_i18n_CN" "${pve_i18n_CN}.${pvever}.bak" || {
    echo "⛔ 备份失败: $pve_i18n_CN"
    exit 1
}
echo "新备份生成: ${pve_i18n_CN}.${pvever}.bak ✅"

echo && sleep 0.5

####################   修改前重装软件包避免重复修改   ####################

spinner() {
    local pid=$1
    local text="$2"
    local delay=0.1
    local spinstr='⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏'

    while kill -0 "$pid" 2>/dev/null; do
        for (( i=0; i<${#spinstr}; i++ )); do
            printf "\r%s %s" "$text" "${spinstr:$i:1}"
            sleep $delay
        done
    done

    printf "\r%s " "$text"
}

echo -e "♻️ 正在重装相关软件包:"

reinstall_packages=(pve-manager pve-i18n)
reinstall_failed=()

for pkg in "${reinstall_packages[@]}"; do
    text="正在重装 $pkg:"

    apt-get install --reinstall -y "$pkg" >/dev/null 2>&1 &
    pid=$!

    spinner "$pid" "$text"

    wait $pid
    if [ $? -eq 0 ]; then
        echo "已完成 ✅"
    else
        echo "重装失败 ⛔"
        reinstall_failed+=("$pkg")
    fi
done

# 最终结果判断
if [ ${#reinstall_failed[@]} -ne 0 ]; then
    echo -e "\n⛔ 软件包重装失败! 请检查你的 apt 源配置或网络连接"
    echo && exit 1
else
    echo -e "相关软件包已重装完成!"
fi

echo && sleep 0.5

####################   软件包依赖检查   ####################

# 软件包依赖
echo -e "🗃️ 正在检查依赖软件包:"
dep_packages=(sudo lm-sensors smartmontools linux-cpupower)
dep_missing=()

# 检查依赖状态
installed_list=$(apt list --installed 2>/dev/null)
for pkg in "${dep_packages[@]}"; do
    if echo "$installed_list" | grep -q "^$pkg/"; then
        echo "$pkg: 已安装 ✅"
    else
        echo "$pkg: 未安装 ⛔"
        dep_missing+=("$pkg")
    fi
done

# 安装缺失的包
if [ ${#dep_missing[@]} -ne 0 ]; then
    echo -e "\n📦 检查到软件包缺失: ${dep_missing[*]} 开始安装..."
    if ! (apt-get update && apt-get install -y "${dep_missing[@]}"); then
        echo -e "\n⛔ 依赖软件包安装失败! 请检查你的 apt 源配置或网络连接"
        echo && exit 1
    fi
    echo -e "✅ 依赖软件包已成功安装!"
else
    echo -e "所有依赖软件包均已安装!"
fi

echo && sleep 0.5

####################   配置设备传感器模块   ####################

echo -e "🧰 正在配置设备传感器模块:"
sensors-detect --auto > /tmp/sensors

drivers=$(sed -n '/Chip drivers/,/\#----cut here/p' /tmp/sensors | sed '/Chip /d;/cut/d')

if [ -n "$drivers" ]; then
    echo "发现传感器模块, 正在配置开机自动加载"
    for drv in $drivers; do
        modprobe "$drv"
        if grep -qx "$drv" /etc/modules; then
            echo "模块 $drv 已存在于 /etc/modules ➡️"
        else
            echo "$drv" >> /etc/modules
            echo "模块 $drv 已添加至 /etc/modules ✅"
        fi
    done
    if [[ -e /etc/init.d/kmod ]]; then
        echo "正在应用模块配置使其立即生效..."
        /etc/init.d/kmod start &>/dev/null
        echo "模块配置已生效 ✅"
    else
        echo "未找到 /etc/init.d/kmod 跳过此步骤 ➡️"
    fi
    echo "设备传感器模块已配置完成!"
elif grep -q "No modules to load, skipping modules configuration" /tmp/sensors; then
    echo "未找到需要手动加载的模块, 跳过配置步骤 (可能已由内核自动加载) ➡️"
elif grep -q "Sorry, no sensors were detected" /tmp/sensors; then
    echo "未检测到任何传感器, 跳过配置步骤 (当前环境可能为虚拟机) ⚠️"
else
    echo "发生预期外的错误, 跳过配置步骤! 你的设备可能不支持或内核未包含相关模块 ⛔"
fi

rm -f /tmp/sensors

# 确保 msr 模块被加载并设为开机自启, 为 turbostat 提供支持
modprobe msr && echo msr > /etc/modules-load.d/turbostat-msr.conf

echo && sleep 0.5

####################   配置 sudo 执行权限   ####################

echo -e "🔩 正在配置必要的执行权限:"
echo -e "允许 www-data 用户以 sudo 权限执行特定监控命令"
SUDOERS_FILE="/etc/sudoers.d/pve-manager-status"
# 首先移除可能被添加的 SUID 权限设置, 以防曾经被其它监控脚本添加
binaries=(/usr/sbin/nvme /usr/bin/iostat /usr/bin/sensors /usr/bin/cpupower /usr/sbin/smartctl /usr/sbin/turbostat)
for bin in "${binaries[@]}"; do
    if [[ -e $bin && -u $bin ]]; then
        chmod -s "$bin" && echo "检测到不安全的 SUID 权限已移除: $bin ⚠️"
    fi
done

# 定义需要 sudo 权限执行命令的绝对路径
SENSORS_PATH=$(command -v sensors)
TURBOSTAT_PATH=$(command -v turbostat)
SMARTCTL_PATH=$(command -v smartctl)

# 配置 sudoers 规则内容
echo -e "正在配置 sudoers 规则内容并进行语法检查..."
read -r -d '' SUDOERS_CONTENT << EOM
# Allow www-data user (PVE Web GUI) to run specific hardware monitoring commands
# This file is managed by pve-manager-status.sh (https://github.com/MiKing233/PVE-Manager-Status)

Cmnd_Alias PVE_MANAGER_STATUS = ${SENSORS_PATH}, ${TURBOSTAT_PATH}, ${SMARTCTL_PATH}
Defaults!PVE_MANAGER_STATUS !log_allowed
Defaults!PVE_MANAGER_STATUS !pam_session

www-data ALL=(root) NOPASSWD: ${SENSORS_PATH}
www-data ALL=(root) NOPASSWD: ${TURBOSTAT_PATH} -S -q -s PkgWatt -i 0.1 -n 1 -c package
www-data ALL=(root) NOPASSWD: ${SMARTCTL_PATH} -a /dev/*
www-data ALL=(root) NOPASSWD: ${SMARTCTL_PATH} ^-i /dev/nvme[0-9]+n[0-9]+$

EOM

# 使用 visudo 在最终添加前对 sudoers 规则执行语法检查
TMP_SUDOERS=$(mktemp)
echo "${SUDOERS_CONTENT}" > "${TMP_SUDOERS}"

if visudo -c -f "${TMP_SUDOERS}" &> /dev/null; then
    echo "sudoers 规则语法检查通过 ✅"
    mv "${TMP_SUDOERS}" "${SUDOERS_FILE}"
    chown root:root "${SUDOERS_FILE}"
    chmod 0440 "${SUDOERS_FILE}"
    echo "已成功配置 sudo 规则于: ${SUDOERS_FILE} 🔐"
else
    echo "⛔ sudoers 规则语法错误, 操作终止!"
    echo -e "\n--- DEBUG INFO START ---"
    echo "生成的 sudoers 规则内容如下:"
    echo "--------------------------------------------------"
    cat "${TMP_SUDOERS}"
    echo "--------------------------------------------------"
    echo
    echo "visudo 语法检查的详细错误信息:"
    echo "--------------------------------------------------"
    visudo -c -f "${TMP_SUDOERS}"
    echo "--------------------------------------------------"
    echo -e "\n--- DEBUG INFO END ---"
    rm -f "${TMP_SUDOERS}"
    echo && exit 1
fi

echo && sleep 0.5

####################   概要页面监控功能实现   ####################

echo -e "📋 正在添加概要页面监控功能:"

# 修改 node.pm 文件前置步骤
tmpf1=$(mktemp /tmp/pve-manager-status.XXXXXX) || exit 1
cat > "$tmpf1" << 'EOF'

        my $cpumodes = `cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_governor`;
        my $cpupowers = `sudo turbostat -S -q -s PkgWatt -i 0.1 -n 1 -c package | grep -v PkgWatt`;
        $res->{cpupower} = $cpumodes . $cpupowers;

        my $cpufreqs = `lscpu | grep MHz`;
        my $threadfreqs = `cat /proc/cpuinfo | grep -i "cpu MHz"`;
        $res->{cpufreq} = $cpufreqs . $threadfreqs;

        $res->{sensors} = `sudo sensors`;
EOF

# 将當前已安装版本写入节点状态 API
printf "        \$res->{pve_manager_status_version} = '%s';\n" "$SCRIPT_VERSION" >> "$tmpf1"

cat >> "$tmpf1" << 'EOF'

        my %pms_io_samples;
        my $pms_read_line = sub {
            my ($path) = @_;
            open my $fh, '<', $path or return undef;
            my $line = <$fh>;
            close $fh;
            return undef unless defined $line;
            chomp $line;
            return $line;
        };

        my $pms_boot = $pms_read_line->('/proc/sys/kernel/random/boot_id');
        my %pms_diskseq;

        for my $path (glob('/sys/block/nvme*n1')) {
            my ($name) = $path =~ m{/((?:nvme)[0-9]+n1)$};
            next unless defined $name;
            my $seq = $pms_read_line->("$path/diskseq");
            $pms_diskseq{$name} = $seq if defined($seq) && $seq =~ /^[0-9]+$/;
        }

        my $pms_time = eval {
            require Time::HiRes;
            sprintf('%.0f', Time::HiRes::clock_gettime(Time::HiRes::CLOCK_MONOTONIC()) * 1000000);
        };

        if (defined($pms_boot) && $pms_boot =~ /^[0-9a-f-]{36}$/ && defined($pms_time) && open(my $stats, '<', '/proc/diskstats')) {
            while (my $line = <$stats>) {
                my (undef, undef, $name, @fields) = split ' ', $line;
                next unless defined($name) && exists $pms_diskseq{$name};
                next unless @fields >= 11 && !grep { $_ !~ /^[0-9]+$/ } @fields;

                my $seq = $pms_read_line->("/sys/block/$name/diskseq");
                next unless defined($seq) && $seq eq $pms_diskseq{$name};

                $pms_io_samples{$name} = join(' ', 'NVMe IO:', $pms_boot, $seq, $name, $pms_time, @fields) . "\n";
            }
            close $stats;
        }

        my $pms_nvme_info = sub {
            my ($controller) = @_;
            return '' unless $controller =~ /^nvme[0-9]+$/ && -c "/dev/$controller";

            my @info;
            my %ns_lines;
            my $ns_pattern = qr/^Namespace ([0-9]+) (?:Size\/Capacity|Size|Capacity|Utilization|Formatted LBA Size|IEEE EUI-64):/;
            if (open my $fh, '-|', 'sudo', '-n', 'smartctl', '-a', "/dev/$controller") {
                while (my $line = <$fh>) {
                    if ($line =~ $ns_pattern) {
                        push @{$ns_lines{$1}}, $line;
                    } elsif ($line =~ /Model Number|Serial Number|Firmware Version|NVMe Version|^Total NVM Capacity:|^Number of Namespaces:|Temperature:|Available Spare:|Available Spare Threshold:|Percentage|Data Unit|Power Cycles|Power On Hours|Unsafe Shutdowns|Integrity Errors|Critical Warning:|Error Information Log Entries:/) {
                        push @info, $line;
                    }
                }
                close $fh; # smartctl -a may return nonzero for valid SMART warnings.
            }

            # Enumerate Linux-visible namespaces through the controller's own sysfs directory.
            my %devices;
            my $complete = 1;
            my $dir = "/sys/class/nvme/$controller";
            if (opendir my $dh, $dir) {
                for my $name (sort readdir $dh) {
                    if ($name =~ /^nvme[0-9]+c[0-9]+n[0-9]+$/) {
                        $complete = 0; # Native multipath needs separate handling.
                        next;
                    }
                    next unless $name =~ /^nvme[0-9]+n[0-9]+$/;
                    my $id = $pms_read_line->("$dir/$name/nsid");
                    if (!defined($id) || $id !~ /^[1-9][0-9]*$/ || $id > 4294967294 || exists $devices{$id}) {
                        $complete = 0;
                        next;
                    }
                    $devices{$id} = $name;
                }
                closedir $dh;
            } else {
                $complete = 0;
            }

            my @ids = sort { $a <=> $b } keys %devices;
            # Without a confirmed list, keep existing details but do not infer total capacity.
            $complete = 0 unless @ids;
            my $has_capacity = sub {
                my ($lines) = @_;
                return scalar grep { /^Namespace [0-9]+ (?:Size\/Capacity|Capacity):\s+([0-9][0-9, ]*)(?:\s+\[.*\])?\s*$/ && $1 =~ /[1-9]/ } @$lines;
            };
            for my $id (@ids) {
                my $lines = $ns_lines{$id} // [];
                # Utilization and EUI-64 are optional; their absence is not a reason to query again.
                next if $has_capacity->($lines) && grep { /^Namespace [0-9]+ Formatted LBA Size:\s+[1-9][0-9]*\s*$/ } @$lines;
                my $device = "/dev/$devices{$id}";
                next unless -b $device;
                my @extra;
                if (open my $fh, '-|', 'sudo', '-n', 'smartctl', '-i', $device) {
                    while (my $line = <$fh>) {
                        push @extra, $line if $line =~ $ns_pattern && $1 eq $id;
                    }
                    if (close($fh) && @extra && ($has_capacity->(\@extra) || !@$lines)) {
                        $ns_lines{$id} = \@extra;
                    }
                }
            }

            # Exclude stale or unrelated Namespace data when enumeration succeeded.
            my @visible = $complete ? @ids : sort { $a <=> $b } keys %ns_lines;
            push @info, 'Namespace IDs: ' . ($complete ? join(' ', @ids) : 'unknown') . "\n";
            push @info, map { @{$ns_lines{$_} // []} } @visible;
            return join('', @info);
        };
EOF

for x in {0..9}; do
    if [ -c "/dev/nvme${x}" ]; then
        cat >> "$tmpf1" << EOF

        my \$nvme${x}_info = \$pms_nvme_info->('nvme${x}');
        my \$nvme${x}_io = \$pms_io_samples{'nvme${x}n1'} // '';
        my \$nvme${x}_pcie = '';
        for my \$link (
            ['PCIe Link', 'current_link_speed', 'current_link_width'],
            ['PCIe Max Link', 'max_link_speed', 'max_link_width']
        ) {
            if (open my \$speed_fh, '<', '/sys/class/nvme/nvme${x}/device/' . \$link->[1]) {
                my \$speed = <\$speed_fh>;
                close \$speed_fh;
                if (open my \$width_fh, '<', '/sys/class/nvme/nvme${x}/device/' . \$link->[2]) {
                    my \$width = <\$width_fh>;
                    close \$width_fh;
                    if (defined \$speed && defined \$width) {
                        chomp(\$speed, \$width);
                        \$nvme${x}_pcie .= "\$link->[0]: \$speed x\$width\n";
                    }
                }
            }
        }
        \$res->{nvme${x}_status} = \$nvme${x}_info . \$nvme${x}_pcie . \$nvme${x}_io;
EOF
    fi
done

cat >> "$tmpf1" << 'EOF'

        $res->{sata_status} = `sudo smartctl -a /dev/sd? | grep -E "Device Model|Capacity|Power_On_Hours|Temperature"`;
EOF

# 在实际修改前检查锚点文本是否存在, 若不存在则报错退出停止修改
if ! grep -q 'PVE::pvecfg::version_text' "$nodes"; then
    echo "⛔ 在 $nodes 中未找到锚点, 操作终止!"
    rm -f "$tmpf1"
    echo -e "⚠️ 锚点'PVE::pvecfg::version_text', 文件可能已更新或与当前版本不兼容"
    echo && exit 1
fi

# 应用更改
sed -i '/PVE::pvecfg::version_text/ r '"$tmpf1"'' "$nodes"

# 验证修改是否成功
if grep -q 'cpupower' "$nodes"; then
    echo "已完成修改: $nodes ✅"
else
    echo "⛔ 检查对 $nodes 添加的内容未生效!"
    rm -f "$tmpf1"
    echo -e "⚠️ 请检查文件权限或手动检查文件内容"
    echo && exit 1
fi

rm -f "$tmpf1"

# 修改 pvemanagerlib.js 文件前置步骤
tmpf2=$(mktemp /tmp/pve-manager-status.XXXXXX) || exit 1
cat > "$tmpf2" << 'EOF'
        {
            itemId: 'cpupower',
            colspan: 2,
            printBar: false,
            title: gettext('CPU能耗'),
            textField: 'cpupower',
            renderer:function(value){
                function colorizeCpuMode(mode) {
                    if (mode === 'powersave') return `<span style="color:var(--pve-manager-status-low); font-weight:bold;">${mode}</span>`;
                    if (mode === 'performance') return `<span style="color:var(--pve-manager-status-high); font-weight:bold;">${mode}</span>`;
                    return `<span style="color:var(--pve-manager-status-medium); font-weight:bold;">${mode}</span>`;
                }
                function colorizeCpuPower(power) {
                    const powerNum = parseFloat(power);
                    if (powerNum < 20) return `<span style="color:var(--pve-manager-status-low); font-weight:bold;">${power} W</span>`;
                    if (powerNum < 50) return `<span style="color:var(--pve-manager-status-medium); font-weight:bold;">${power} W</span>`;
                    return `<span style="color:var(--pve-manager-status-high); font-weight:bold;">${power} W</span>`;
                }
                const w0 = value.split('\n')[0].split(' ')[0];
                const w1 = value.split('\n')[1].split(' ')[0];
                return `CPU电源模式: ${colorizeCpuMode(w0)} | CPU功耗: ${colorizeCpuPower(w1)}`
            }
        },
        {
            itemId: 'cpufreq',
            colspan: 2,
            printBar: false,
            title: gettext('CPU频率'),
            textField: 'cpufreq',
            renderer:function(value){
                function colorizeCpuFreq(freq) {
                    const freqNum = parseFloat(freq);
                    if (freqNum < 1500) return `<span style="color:var(--pve-manager-status-low); font-weight:bold;">${freq} MHz</span>`;
                    if (freqNum < 3000) return `<span style="color:var(--pve-manager-status-medium); font-weight:bold;">${freq} MHz</span>`;
                    return `<span style="color:var(--pve-manager-status-high); font-weight:bold;">${freq} MHz</span>`;
                }
                const f0 = value.match(/cpu MHz.*?([\d]+)/)[1];
                const f1 = value.match(/CPU min MHz.*?([\d]+)/)[1];
                const f2 = value.match(/CPU max MHz.*?([\d]+)/)[1];
                return `CPU实时: ${colorizeCpuFreq(f0)} | 最小: ${f1} MHz | 最大: ${f2} MHz `
            }
        },
        {
            itemId: 'sensors',
            colspan: 2,
            printBar: false,
            title: gettext('传感器'),
            textField: 'sensors',
            renderer: function(value) {
                function colorizeTemp(temp, mediumThreshold, highThreshold) {
                    const tempNum = parseFloat(temp);
                    if (tempNum < mediumThreshold) return `<span style="color:var(--pve-manager-status-low); font-weight:bold;">${temp}°C</span>`;
                    if (tempNum < highThreshold) return `<span style="color:var(--pve-manager-status-medium); font-weight:bold;">${temp}°C</span>`;
                    return `<span style="color:var(--pve-manager-status-high); font-weight:bold;">${temp}°C</span>`;
                }
                const colorizeCpuTemp = temp => colorizeTemp(temp, 60, 80);
                const colorizeGpuTemp = temp => colorizeTemp(temp, 60, 80);
                const colorizeAcpiTemp = temp => colorizeTemp(temp, 60, 80);
                const colorizePchTemp = temp => colorizeTemp(temp, 70, 85);
                function colorizeFanRpm(rpm) {
                    const rpmNum = parseFloat(rpm);
                    if (rpmNum < 1500) return `<span style="color:var(--pve-manager-status-low); font-weight:bold;">${rpm}转/分钟</span>`;
                    if (rpmNum < 3000) return `<span style="color:var(--pve-manager-status-medium); font-weight:bold;">${rpm}转/分钟</span>`;
                    return `<span style="color:var(--pve-manager-status-high); font-weight:bold;">${rpm}转/分钟</span>`;
                }
                value = value.replace(/Â/g, '');
                let data = [];
                let cpus = value.matchAll(/^(?:coretemp-isa|k10temp-pci)-(\w{4})$\n.*?\n((?:Package|Core|Tctl)[\s\S]*?^\n)+/gm);
                for (const cpu of cpus) {
                    let cpuNumber = parseInt(cpu[1], 10);
                    data[cpuNumber] = {
                        packages: [],
                        cores: []
                    };

                    let packages = cpu[2].matchAll(/^(?:Package id \d+|Tctl):\s*\+([^°C ]+).*$/gm);
                    for (const package of packages) {
                        data[cpuNumber]['packages'].push(package[1]);
                    }
                    let cores = cpu[2].matchAll(/^Core (\d+):\s*\+([^°C ]+).*$/gm);
                    for (const core of cores) {
                        var corecombi = `核心 ${core[1]}: ${colorizeCpuTemp(core[2])}`
                        data[cpuNumber]['cores'].push(corecombi);
                    }
                }

                const pchTemps = [];
                for (const block of value.split(/\r?\n[ \t]*\r?\n/)) {
                    if (!/^pch_[a-z0-9_]+-virtual-\d+(?:\r?\n|$)/.test(block)) continue;
                    for (const temp of block.matchAll(/^temp\d+:[ \t]*([+-]?\d+(?:\.\d+)?)[ \t]*°C/gm)) {
                        pchTemps.push(temp[1].replace(/^\+/, ''));
                    }
                }
                let pchRendered = false;

                let output = '';
                for (const [i, cpu] of data.entries()) {
                    if (cpu.packages.length > 0) {
                        for (const packageTemp of cpu.packages) {
                            output += `CPU ${i}: ${colorizeCpuTemp(packageTemp)} | `;
                        }
                    }

                    let gpus = value.matchAll(/^amdgpu-pci-(\w*)$\n((?!edge:)[ \S]*?\n)*((?:edge)[\s\S]*?^\n)+/gm);
                    for (const gpu of gpus) {
                        let gpuNumber = 0;
                        data[gpuNumber] = {
                            edges: []
                        };

                        let edges = gpu[3].matchAll(/^edge:\s*\+([^°C ]+).*$/gm);
                        for (const edge of edges) {
                            data[gpuNumber]['edges'].push(edge[1]);
                        }

                        for (const [k, gpu] of data.entries()) {
                            if (gpu.edges.length > 0) {
                                output += '核显: ';
                                for (const edgeTemp of gpu.edges) {
                                    output += `${colorizeGpuTemp(edgeTemp)}, `;
                                }
                                output = output.slice(0, -2);
                                output += ' | ';
                            } else {
                                output = output.slice(0, -2);
                            }
                        }
                    }

                    let acpitzs = value.matchAll(/^acpitz-acpi-(\d*)$\n.*?\n((?:temp)[\s\S]*?^\n)+/gm);
                    for (const acpitz of acpitzs) {
                        let acpitzNumber = parseInt(acpitz[1], 10);
                        data[acpitzNumber] = {
                            acpisensors: []
                        };

                        let acpisensors = acpitz[2].matchAll(/^temp\d+:\s*\+([^°C ]+).*$/gm);
                        for (const acpisensor of acpisensors) {
                            data[acpitzNumber]['acpisensors'].push(acpisensor[1]);
                        }

                        for (const [k, acpitz] of data.entries()) {
                            if (acpitz.acpisensors.length > 0) {
                                output += '主板: ';
                                for (const acpiTemp of acpitz.acpisensors) {
                                    output += `${colorizeAcpiTemp(acpiTemp)}, `;
                                }
                                output = output.slice(0, -2);
                                output += ' | ';
                            } else {
                                output = output.slice(0, -2);
                            }
                        }
                    }

                    if (!pchRendered && pchTemps.length > 0) {
                        output += `PCH: ${pchTemps.map(colorizePchTemp).join(', ')} | `;
                        pchRendered = true;
                    }

                    let FunStates = value.matchAll(/^(?:[a-zA-z]{2,3}\d{4}|dell_smm)-isa-(\w{4})$\n((?![ \S]+: *\d+ +RPM)[ \S]*?\n)*((?:[ \S]+: *\d+ RPM)[\s\S]*?^\n)+/gm);
                    for (const FunState of FunStates) {
                        let FanNumber = 0;
                        data[FanNumber] = {
                            rotationals: [],
                            cpufans: [],
                            motherboardfans: [],
                            pumpfans: [],
                            systemfans: []
                        };

                        let rotationals = FunState[3].match(/^([ \S]+: *[0-9]\d* +RPM)[ \S]*?$/gm);
                        for (const rotational of rotationals) {
                            if (rotational.toLowerCase().indexOf("pump") !== -1 || rotational.toLowerCase().indexOf("opt") !== -1){
                                let pumpfans = rotational.matchAll(/^[ \S]+: *([1-9]\d*) +RPM[ \S]*?$/gm);
                                for (const pumpfan of pumpfans) {
                                    data[FanNumber]['pumpfans'].push(pumpfan[1]);
                                }
                            } else if (rotational.toLowerCase().indexOf("cpu") !== -1 || rotational.toLowerCase().indexOf("processor") !== -1){
                                let cpufans = rotational.matchAll(/^[ \S]+: *([1-9]\d*) +RPM[ \S]*?$/gm);
                                for (const cpufan of cpufans) {
                                    data[FanNumber]['cpufans'].push(cpufan[1]);
                                }
                            } else if (rotational.toLowerCase().indexOf("motherboard") !== -1){
                                let motherboardfans = rotational.matchAll(/^[ \S]+: *([1-9]\d*) +RPM[ \S]*?$/gm);
                                for (const motherboardfan of motherboardfans) {
                                    data[FanNumber]['motherboardfans'].push(motherboardfan[1]);
                                }
                            }  else {
                                let systemfans = rotational.matchAll(/^[ \S]+: *([1-9]\d*) +RPM[ \S]*?$/gm);
                                for (const systemfan of systemfans) {
                                    data[FanNumber]['systemfans'].push(systemfan[1]);
                                }
                            }
                        }

                        for (const [j, FunState] of data.entries()) {
                            if (FunState.cpufans.length > 0 || FunState.motherboardfans.length > 0 || FunState.pumpfans.length > 0 || FunState.systemfans.length > 0) {
                                output += '风扇: ';
                                if (FunState.cpufans.length > 0) {
                                    output += 'CPU-';
                                    for (const cpufan_value of FunState.cpufans) {
                                        output += `${colorizeFanRpm(cpufan_value)}, `;
                                    }
                                }

                                if (FunState.motherboardfans.length > 0) {
                                    output += '主板-';
                                    for (const motherboardfan_value of FunState.motherboardfans) {
                                        output += `${colorizeFanRpm(motherboardfan_value)}, `;
                                    }
                                }

                                if (FunState.pumpfans.length > 0) {
                                    output += '水冷-';
                                    for (const pumpfan_value of FunState.pumpfans) {
                                        output += `${colorizeFanRpm(pumpfan_value)}, `;
                                    }
                                }

                                if (FunState.systemfans.length > 0) {
                                    if (FunState.cpufans.length > 0 || FunState.pumpfans.length > 0) {
                                        output += '系统-';
                                    }
                                    for (const systemfan_value of FunState.systemfans) {
                                        output += `${colorizeFanRpm(systemfan_value)}, `;
                                    }
                                }
                                output = output.slice(0, -2);
                                output += ' | ';
                            } else if (FunState.cpufans.length == 0 && FunState.pumpfans.length == 0 && FunState.systemfans.length == 0) {
                                output += ' 风扇: 停转';
                                output += ' | ';
                            } else {
                                output = output.slice(0, -2);
                            }
                        }
                    }
                    output = output.slice(0, -2);

                    if (cpu.cores.length > 1) {
                        output += '\n';
                        for (j = 1;j < cpu.cores.length;) {
                            for (const coreTemp of cpu.cores) {
                                output += `${coreTemp} | `;
                                j++;
                                if ((j-1) % 4 == 0){
                                    output = output.slice(0, -2);
                                    output += '\n';
                                }
                            }
                        }
                        output = output.slice(0, -2);
                    }
                    output += '\n';
                }

                output = output.slice(0, -2);
                return output.replace(/\n/g, '<br>');
            }
        },
        {
            itemId: 'corefreq',
            colspan: 2,
            printBar: false,
            title: gettext('核心频率'),
            textField: 'cpufreq',
            renderer: function(value) {
                function colorizeCpuFreq(freq) {
                    const freqNum = parseFloat(freq);
                    if (freqNum < 1500) return `<span style="color:var(--pve-manager-status-low); font-weight:bold;">${freq} MHz</span>`;
                    if (freqNum < 3000) return `<span style="color:var(--pve-manager-status-medium); font-weight:bold;">${freq} MHz</span>`;
                    return `<span style="color:var(--pve-manager-status-high); font-weight:bold;">${freq} MHz</span>`;
                }
                const freqMatches = value.matchAll(/^cpu MHz\s*:\s*([\d\.]+)/gm);
                const frequencies = [];

                for (const match of freqMatches) {
                    const coreNum = frequencies.length + 1;
                    frequencies.push(`线程 ${coreNum}: ${colorizeCpuFreq(parseInt(match[1]))}`);
                }

                if (frequencies.length === 0) {
                    return '无法获取CPU频率信息';
                }

                const groupedFreqs = [];
                for (let i = 0; i < frequencies.length; i += 4) {
                    const group = frequencies.slice(i, i + 4);
                    groupedFreqs.push(group.join(' | '));
                }

                return groupedFreqs.join('<br>');
            }
        },
EOF

for x in {0..9}; do
    if [ -c "/dev/nvme${x}" ]; then
        cat >> "$tmpf2" << EOF
        {
            itemId: 'nvme${x}-status',
            colspan: 2,
            printBar: false,
            title: gettext('NVMe${x}硬盘'),
            textField: 'nvme${x}_status',
            renderer:function(value){
                function getSsdLifeColor(life) {
                    const lifeNum = parseFloat(life);
                    if (lifeNum < 50) return 'var(--pve-manager-status-high)';
                    if (lifeNum < 80) return 'var(--pve-manager-status-medium)';
                    return 'var(--pve-manager-status-low)';
                }
                function getSsdHealthColor(state) {
                    const colors = {
                        good: 'var(--pve-manager-status-low)',
                        warning: 'var(--pve-manager-status-medium)',
                        critical: 'var(--pve-manager-status-high)',
                        unknown: 'var(--pve-manager-status-unknown)'
                    };
                    return colors[state];
                }

                function colorizeSsdHealth(text, state) {
                    return '<span style="color:' + getSsdHealthColor(state) + '; font-weight:bold;">' +
                        Ext.String.htmlEncode(String(text)) + '</span>';
                }

                function parseNvmeCapacity(value) {
                    const match = value.trim().match(/^([0-9]+|[0-9]{1,3}(?:[ ,][0-9]{3})+)(?:\s+\[([0-9]+(?:\.[0-9]+)?)\s+([kMGTPEZY]?B)\])?$/i);
                    if (!match) return null;
                    const bytes = BigInt(match[1].replace(/[ ,]/g, ''));
                    return {bytes, amount: match[2] || bytes.toString(), unit: match[3] || 'B'};
                }

                function parseNvmeDeviceInfo(value) {
                    const ids = value.match(/^Namespace IDs: *([0-9]+(?: [0-9]+)*) *$/m);
                    const expected = ids ? ids[1].split(' ').map(Number) : null;
                    const maxLink = value.match(/^PCIe Max Link: *(.*)$/m);
                    const namespaces = new Map();
                    for (const id of expected || []) namespaces.set(id, {id});
                    for (const match of value.matchAll(/^Namespace ([0-9]+) (Size\/Capacity|Size|Capacity|Utilization|Formatted LBA Size|IEEE EUI-64): *(.*)$/gm)) {
                        const id = Number(match[1]);
                        if (!Number.isSafeInteger(id) || id < 1 || id > 0xFFFFFFFE) continue;
                        if (!namespaces.has(id)) namespaces.set(id, {id});
                        const ns = namespaces.get(id);
                        const raw = match[3].trim();
                        switch (match[2]) {
                            case 'Size/Capacity': ns.size = ns.capacity = parseNvmeCapacity(raw); break;
                            case 'Size': ns.size = parseNvmeCapacity(raw); break;
                            case 'Capacity': ns.capacity = parseNvmeCapacity(raw); break;
                            case 'Utilization': ns.used = parseNvmeCapacity(raw); break;
                            case 'Formatted LBA Size':
                                if (/^[0-9]+$/.test(raw) && Number(raw) > 0) ns.lba = raw;
                                break;
                            case 'IEEE EUI-64':
                                if (/^[0-9a-f]{6} [0-9a-f]{10}$/i.test(raw) || /^[0-9a-f]{16}$/i.test(raw)) {
                                    if (/[1-9a-f]/i.test(raw)) ns.eui = raw;
                                }
                                break;
                        }
                    }
                    return {
                        count: expected ? String(expected.length) : null,
                        expected,
                        maxLink: maxLink ? maxLink[1].trim() : '',
                        namespaces: Array.from(namespaces.values()).sort((a, b) => a.id - b.id)
                    };
                }

                function getNvmeCapacity(value, info) {
                    const match = value.match(/^Total NVM Capacity: *(.*)$/m);
                    const total = match ? parseNvmeCapacity(match[1]) : null;
                    if (total && total.bytes > 0n) return total.amount + total.unit;

                    const namespaces = info.namespaces;
                    // Require valid capacity for every Linux-visible Namespace ID.
                    const expected = info.expected;
                    if (!expected || !expected.length || new Set(expected).size !== expected.length ||
                        namespaces.length !== expected.length || namespaces.some(ns => !expected.includes(ns.id) ||
                            !ns.capacity || ns.capacity.bytes <= 0n)) return '';
                    if (namespaces.length === 1) {
                        const cap = namespaces[0].capacity;
                        return cap.amount + cap.unit;
                    }

                    const bytes = namespaces.reduce((sum, ns) => sum + ns.capacity.bytes, 0n);
                    const units = ['B', 'kB', 'MB', 'GB', 'TB', 'PB', 'EB', 'ZB', 'YB'];
                    let divisor = 1n;
                    let index = 0;
                    while (index < units.length - 1 && bytes >= divisor * 1000n) {
                        divisor *= 1000n;
                        index++;
                    }
                    if (index === 0) return bytes.toString() + units[index];
                    const decimals = bytes < divisor * 10n ? 2 : bytes < divisor * 100n ? 1 : 0;
                    const scale = 10n ** BigInt(decimals);
                    const amount = (bytes * scale / divisor).toString().padStart(decimals + 1, '0');
                    return (decimals ? amount.slice(0, -decimals) + '.' + amount.slice(-decimals) : amount) + units[index];
                }

                function formatNvmeLink(raw) {
                    const match = (raw || '').trim().match(/^([0-9]+(?:\.[0-9]+)?)\s+GT\/s(?:\s+PCIe)?\s+x([0-9]+)$/i);
                    if (!match || Number(match[1]) <= 0 || Number(match[2]) <= 0) return {text: raw || ''};
                    const speed = Number(match[1]);
                    const width = Number(match[2]);
                    const generations = {'2.5': '1.0', '5': '2.0', '8': '3.0', '16': '4.0', '32': '5.0', '64': '6.0'};
                    const gen = generations[speed];
                    return {speed, width, text: gen ? 'PCIe ' + gen + ' x' + width : raw};
                }

                function renderNvmeDeviceInfo(nvme, health) {
                    const encode = text => Ext.String.htmlEncode(String(text));
                    const unknown = colorizeSsdHealth('无法获取', 'unknown');
                    const format = text => text ? encode(text) : unknown;
                    const model = nvme.Models[0];
                    const capacity = (nvme.Capacitys[0] || '').replace(/ |,/gm, '');
                    const info = nvme.Device_Info;
                    const divider = '<div style="border-top:1px solid currentColor; opacity:0.25; margin:5px 0;"></div>';
                    const groups = [
                        ['<b>NVMe${x} 硬盘信息</b>', '型号: ' + format(model)].join('<br>'),
                        ['总容量: ' + format(capacity), '命名空间数量 (Namespaces): ' + format(info.count)].join('<br>')
                    ];

                    for (const ns of info.namespaces) {
                        const cap = ns.capacity;
                        const used = ns.used;
                        const valid = cap && cap.bytes > 0n && used && used.bytes <= cap.bytes;
                        const pct = valid ? Number((used.bytes * 10000n + cap.bytes / 2n) / cap.bytes) / 100 : null;
                        const state = pct === null ? 'unknown' : pct >= 90 ? 'critical' : pct >= 80 ? 'warning' : 'good';
                        const amount = cap ? (valid && used.unit.toUpperCase() !== cap.unit.toUpperCase()
                            ? used.amount + ' ' + used.unit + ' / ' + cap.amount + ' ' + cap.unit
                            : (valid ? used.amount : '--') + ' / ' + cap.amount + ' ' + cap.unit) : '-- / --';
                        const barStyle = pct === null
                            ? 'width:100%; opacity:0.5; background:repeating-linear-gradient(135deg, transparent 0px, transparent 4px, ' + getSsdHealthColor(state) + ' 4px, ' + getSsdHealthColor(state) + ' 6px);'
                            : 'width:' + pct + '%; background:' + getSsdHealthColor(state) + ';';
                        const rows = [
                            '命名空间' + ns.id + ' 使用量: ' + encode(amount) + ' [' + (pct === null ? unknown : colorizeSsdHealth(pct.toFixed(2) + '%', state)) + ']',
                            '<div style="height:9px; margin:3px 0; background:rgba(128,128,128,0.2); border-radius:3px; overflow:hidden;"><div style="height:100%; ' + barStyle + '"></div></div>'
                        ];
                        if (ns.eui) rows.push('IEEE EUI-64: ' + encode(ns.eui));
                        rows.push('逻辑块大小: ' + format(ns.lba ? ns.lba + 'B' : ''));
                        groups.push(rows[0] + rows[1] + rows.slice(2).join('<br>'));
                    }
                    if (!info.namespaces.length) groups.push('命名空间详情: ' + unknown);

                    const current = formatNvmeLink(nvme.PCIe_Links[0]);
                    const maximum = formatNvmeLink(info.maxLink);
                    const limited = Number.isFinite(current.speed) && Number.isFinite(maximum.speed) &&
                        current.speed <= maximum.speed && current.width <= maximum.width &&
                        (current.speed < maximum.speed || current.width < maximum.width);
                    const link = [
                        'NVMe 版本: ' + format(nvme.NVMe_Versions[0]),
                        '连接速率: ' + (limited ? colorizeSsdHealth(current.text, 'warning') : format(current.text))
                    ];
                    if (limited) {
                        link.push('<i class="fa fa-exclamation-circle warning"></i> ' +
                            colorizeSsdHealth('当前连接低于设备支持的最大速率 ' + maximum.text, 'warning'));
                    }
                    groups.push(link.join('<br>'));
                    groups.push(['序列号: ' + format(nvme.Serials[0]), '固件版本: ' + format(nvme.Firmwares[0])].join('<br>'));

                    return '型号: <span style="cursor:help; white-space:nowrap;" data-qwidth="300" data-qtip="' +
                        encode('<div style="white-space:nowrap;">' + groups.join(divider) + '</div>') + '">' + colorizeSsdHealth(model || '无法获取', model ? health.state : 'unknown') +
                        ' | 容量: ' + format(capacity) + ' <i class="fa fa-info-circle info-blue"></i></span>';
                }

                function getSsdHealth(nvme) {
                    function readCount(values) {
                        const value = (values?.[0] ?? '').trim();
                        if (!/^(?:[0-9]+|[0-9]{1,3}(?:[ ,][0-9]{3})+)$/.test(value)) return null;
                        return value.replace(/[ ,]/g, '').replace(/^0+(?=[0-9])/, '');
                    }

                    function readPercent(values) {
                        const value = (values?.[0] ?? '').trim();
                        return /^[0-9]{1,3}%$/.test(value) && parseInt(value, 10) <= 100 ? value : null;
                    }

                    const raw = (nvme.Critical_Warnings?.[0] ?? '').trim();
                    const mask = /^0x[0-9a-f]{1,2}$/i.test(raw) ? parseInt(raw, 16) : null;
                    const hex = mask === null ? '无法获取' : '0x' + mask.toString(16).toUpperCase().padStart(2, '0');

                    const media = readCount(nvme.Integrity_Errors);
                    const errors = readCount(nvme.Error_Log_Entries);
                    const spare = readPercent(nvme.Available_Spares);
                    const threshold = readPercent(nvme.Available_Spare_Thresholds);

                    const version = (nvme.NVMe_Versions?.[0] ?? '').match(/^([0-9]+)\.([0-9]+)/);
                    const ipsSupported = version && (Number(version[1]) > 2 || (Number(version[1]) === 2 && Number(version[2]) >= 3));

                    const definitions = [
                        [0x01, 'critical', '备用空间不足', '可用备用空间低于设备设定的阈值'],
                        [0x02, 'warning', '硬盘温度异常', '硬盘温度超出设定的正常温度范围'],
                        [0x04, 'critical', '可靠性下降', '设备因介质错误或内部错误等因素导致可靠性下降'],
                        [0x08, 'critical', '介质只读', '存储介质已进入只读模式'],
                        [0x10, 'critical', '易失性内存备援故障', '用于保护易失性内存数据的备援装置发生故障'],
                        [0x20, 'critical', '持久性内存区域异常', '持久性内存区域已进入只读状态或可靠性下降'],
                        ipsSupported
                            ? [0x40, 'critical', '控制器配置状态不确定', '配置变更失败且无法恢复先前配置']
                            : [0x40, 'warning', '未知警告位', '无法根据当前 NVMe 协议版本确定该警告位的含义'],
                        [0x80, 'warning', '未知警告位', '检测到尚未定义的保留警告位']
                    ];

                    const warnings = mask === null ? [] : definitions.filter(w => (mask & w[0]) !== 0);
                    const warningState = warnings.some(w => w[1] === 'critical') ? 'critical'
                        : warnings.length > 0 ? 'warning'
                        : mask === null ? 'unknown' : 'good';

                    const hasMedia = media !== null && media !== '0';
                    const hasErrors = errors !== null && errors !== '0';
                    const incomplete = mask === null || media === null || errors === null;

                    const state = hasMedia || warningState === 'critical' ? 'critical'
                        : hasErrors || warningState === 'warning' ? 'warning'
                        : incomplete ? 'unknown' : 'good';

                    return {
                        state, warningState, warnings, hex,
                        media, errors, spare, threshold,
                        hasMedia, hasErrors, incomplete
                    };
                }

                function renderSsdHealth(health) {
                    const labels = {
                        good: '最佳',
                        warning: '警告',
                        critical: '严重',
                        unknown: '未知'
                    };

                    const icons = {
                        good: 'fa-check-circle good',
                        warning: 'fa-exclamation-circle warning',
                        critical: 'fa-times-circle critical',
                        unknown: 'fa-question-circle faded'
                    };

                    const status = labels[health.state];
                    const icon = icons[health.state];
                    const details = [];

                    if (health.warnings.length === 1) {
                        details.push(colorizeSsdHealth(health.warnings[0][2], health.warningState));
                    } else if (health.warnings.length > 1) {
                        details.push(colorizeSsdHealth('健康警告: ' + health.warnings.length + '项 (' + health.hex + ')', health.warningState));
                    }

                    if (health.hasMedia) {
                        details.push('介质错误: ' + colorizeSsdHealth(health.media + '次', 'critical'));
                    }
                    if (health.hasErrors) {
                        details.push('错误日志: ' + colorizeSsdHealth(health.errors + '条', 'warning'));
                    }
                    if (health.incomplete) {
                        details.push(colorizeSsdHealth('健康数据不完整', 'unknown'));
                    }
                    if (details.length === 0) {
                        details.push(colorizeSsdHealth('未检测到异常', 'good'));
                    }

                    const tip = [
                        '<b>NVMe${x} 健康状态详情</b>',
                        '状态: ' + colorizeSsdHealth(status, health.state),
                        '健康警告: ' + colorizeSsdHealth(health.hex, health.warningState)
                    ];

                    if (health.warningState === 'good') {
                        tip.push(colorizeSsdHealth('未检测到异常警告', 'good'));
                    }

                    for (const [bit, state, label, description] of health.warnings) {
                        tip.push(colorizeSsdHealth('0x' + bit.toString(16).toUpperCase().padStart(2, '0') + ' - ' + label, state));
                        tip.push(Ext.String.htmlEncode(description));
                    }

                    const spareState = health.spare === null ? 'unknown'
                        : health.warnings.some(w => w[0] === 0x01) ? 'critical' : 'good';

                    tip.push(
                        '可用备用空间: ' + colorizeSsdHealth(health.spare ?? '无法获取', spareState),
                        '备用空间阈值: ' + Ext.String.htmlEncode(health.threshold ?? '无法获取'),
                        '错误日志条目: ' + colorizeSsdHealth(health.errors === null ? '无法获取' : health.errors + '条', health.errors === null ? 'unknown' : health.hasErrors ? 'warning' : 'good'),
                        '介质与数据完整性错误: ' + colorizeSsdHealth(health.media === null ? '无法获取' : health.media + '次', health.media === null ? 'unknown' : health.hasMedia ? 'critical' : 'good')
                    );

                    if (health.hasMedia || health.hasErrors) {
                        tip.push('错误计数为历史累计值，不代表当前仍在发生错误。');
                    }
                    if (health.incomplete) {
                        tip.push('部分健康数据未能成功获取。');
                    }

                    return '<span style="display:inline-block; max-width:100%; white-space:nowrap; overflow:hidden; text-overflow:ellipsis; vertical-align:bottom;">状态: <span style="cursor:help;" data-qtip="' +
                        Ext.String.htmlEncode(tip.join('<br>')) + '">' + colorizeSsdHealth(status, health.state) +
                        ' <i class="fa ' + icon + '"></i> | ' +
                        details.join(' | ') + ' <i class="fa fa-info-circle info-blue"></i></span></span>';
                }
                function colorizeSsdLife(life) {
                    const color = getSsdLifeColor(life);
                    return \`<span style="color:\${color}; font-weight:bold;">\${life}%</span>\`;
                }
                function colorizeSsdTemp(temp) {
                    const tempNum = parseFloat(temp);
                    if (tempNum < 50) return \`<span style="color:var(--pve-manager-status-low); font-weight:bold;">\${temp}°C</span>\`;
                    if (tempNum < 70) return \`<span style="color:var(--pve-manager-status-medium); font-weight:bold;">\${temp}°C</span>\`;
                    return \`<span style="color:var(--pve-manager-status-high); font-weight:bold;">\${temp}°C</span>\`;
                }
                function colorizeSsdLoad(load) {
                    const loadNum = parseFloat(load);
                    if (loadNum < 50) return \`<span style="color:var(--pve-manager-status-low); font-weight:bold;">\${load}%</span>\`;
                    if (loadNum < 80) return \`<span style="color:var(--pve-manager-status-medium); font-weight:bold;">\${load}%</span>\`;
                    return \`<span style="color:var(--pve-manager-status-high); font-weight:bold;">\${load}%</span>\`;
                }
                function colorizeIoSpeed(speed) {
                    const speedNum = parseFloat(speed);
                    if (speedNum > 1000) return \`<span style="color:var(--pve-manager-status-high); font-weight:bold;">\${speed}MiB/s</span>\`;
                    if (speedNum < 100) return \`<span style="color:var(--pve-manager-status-low); font-weight:bold;">\${speed}MiB/s</span>\`;
                    return \`<span style="color:var(--pve-manager-status-medium); font-weight:bold;">\${speed}MiB/s</span>\`;
                }
                function colorizeIoLatency(latency) {
                    const latencyNum = parseFloat(latency);
                    if (latencyNum > 5) return \`<span style="color:var(--pve-manager-status-high); font-weight:bold;">\${latency}ms</span>\`;
                    if (latencyNum < 1) return \`<span style="color:var(--pve-manager-status-low); font-weight:bold;">\${latency}ms</span>\`;
                    return \`<span style="color:var(--pve-manager-status-medium); font-weight:bold;">\${latency}ms</span>\`;
                }
                function getNvmeIo(value, field) {
                    const sample = typeof value === 'string' && value.match(/^NVMe IO: ([0-9a-f-]{36}) ([0-9]+) (nvme${x}n1) ([0-9]+) ([0-9]+(?: [0-9]+){10}(?: [^ \r\n]+)*)$/m);
                    if (!sample) {
                        delete field.pmsNvmeIo;
                        return {state: 'unknown'};
                    }

                    const identity = sample.slice(1, 4).join(':');
                    const time = BigInt(sample[4]);
                    const counters = sample[5].split(' ').slice(0, 17).map(n => /^[0-9]+$/.test(n) ? BigInt(n) : null);
                    const previous = field.pmsNvmeIo;
                    const current = {identity, time, counters, result: {state: 'pending', inFlight: Number(counters[8])}};

                    if (previous && previous.identity === identity) {
                        if (time <= previous.time) return previous.result;
                        const elapsed = Number(time - previous.time) / 1000000;
                        const delta = i => typeof counters[i] === 'bigint' && typeof previous.counters[i] === 'bigint' && counters[i] >= previous.counters[i]
                            ? Number(counters[i] - previous.counters[i]) : null;
                        const core = [0, 2, 3, 4, 6, 7, 9].map(delta);

                        if (elapsed <= 10 && core.every(n => n !== null)) {
                            const [reads, readSectors, readMs, writes, writeSectors, writeMs, busyMs] = core;
                            const average = (total, count) => count ? total / count : 0;
                            const rate = count => count === null ? null : count / elapsed;
                            const mergedRatio = (merged, count) => merged === null ? null : average(merged * 100, merged + count);
                            const readMerged = delta(1);
                            const writeMerged = delta(5);
                            const weightedMs = delta(10);
                            const discard = [11, 12, 13, 14].map(delta);
                            const flush = [15, 16].map(delta);

                            current.result = {
                                state: 'ready',
                                elapsed,
                                inFlight: current.result.inFlight,
                                readSpeed: readSectors / 2048 / elapsed,
                                writeSpeed: writeSectors / 2048 / elapsed,
                                readLatency: average(readMs, reads),
                                writeLatency: average(writeMs, writes),
                                load: Math.min(100, busyMs / (elapsed * 10)),
                                readIops: rate(reads),
                                writeIops: rate(writes),
                                totalIops: rate(reads + writes),
                                readSize: average(readSectors / 2, reads),
                                writeSize: average(writeSectors / 2, writes),
                                readMergeRate: rate(readMerged),
                                writeMergeRate: rate(writeMerged),
                                readMergeRatio: mergedRatio(readMerged, reads),
                                writeMergeRatio: mergedRatio(writeMerged, writes),
                                queue: weightedMs === null ? null : weightedMs / (elapsed * 1000)
                            };

                            if (discard.every(n => n !== null)) {
                                const [count, merged, sectors, ms] = discard;
                                current.result.discard = {
                                    iops: rate(count), latency: average(ms, count), speed: rate(sectors / 2048),
                                    size: average(sectors / 2, count), mergeRate: rate(merged), mergeRatio: mergedRatio(merged, count)
                                };
                            }
                            if (flush.every(n => n !== null)) {
                                const [count, ms] = flush;
                                current.result.flush = {iops: rate(count), latency: average(ms, count)};
                            }
                        }
                    }

                    field.pmsNvmeIo = current;
                    return current.result;
                }

                const io = getNvmeIo(value, this);

                function formatIo(metric, unit, renderer, detail = false) {
                    if (io.state === 'ready' && Number.isFinite(metric)) {
                        return renderer(metric.toFixed(2));
                    }
                    return colorizeSsdHealth(
                        detail ? '--' : (io.state === 'pending' ? '0.00' : '--') + unit,
                        'unknown'
                    );
                }

                function formatIoDetail(metric, unit = '', digits = 2) {
                    return Number.isFinite(metric) ? metric.toFixed(digits) + unit : colorizeSsdHealth('--', 'unknown');
                }

                function formatIoRate(metric, unit = '') {
                    if (!Number.isFinite(metric)) return colorizeSsdHealth('--', 'unknown');
                    const text = metric > 0 && metric < 1 ? '<1' : Math.round(metric).toLocaleString('en-US');
                    return Ext.String.htmlEncode(text + unit);
                }

                function renderNvmeIo() {
                    const readSpeed = formatIo(io.readSpeed, 'MiB/s', colorizeIoSpeed, true);
                    const writeSpeed = formatIo(io.writeSpeed, 'MiB/s', colorizeIoSpeed, true);
                    const readLatency = formatIo(io.readLatency, 'ms', colorizeIoLatency, true);
                    const writeLatency = formatIo(io.writeLatency, 'ms', colorizeIoLatency, true);
                    const tip = ['<b>NVMe${x} I/O 详情</b>'];

                    if (io.state === 'pending') {
                        tip.push(colorizeSsdHealth('等待采样，尚未获取有效数据', 'unknown'));
                    } else if (io.state === 'unknown') {
                        tip.push(colorizeSsdHealth('无法获取 I/O 数据', 'unknown'));
                    }

                    tip.push(
                        '采样间隔: ' + formatIoDetail(io.elapsed, 's', 3),
                        'I/O 活跃时间占比: ' + formatIo(io.load, '%', colorizeSsdLoad, true),
                        '读写总 IOPS: ' + formatIoRate(io.totalIops),
                        '平均队列长度: ' + formatIoDetail(io.queue),
                        '当前未完成 I/O: ' + formatIoDetail(io.inFlight, '', 0)
                    );

                    const rows = [
                        ['速度', readSpeed, writeSpeed],
                        ['平均延迟', readLatency, writeLatency],
                        ['IOPS', formatIoRate(io.readIops), formatIoRate(io.writeIops)],
                        ['平均请求大小', formatIoDetail(io.readSize, 'KiB'), formatIoDetail(io.writeSize, 'KiB')],
                        ['合并请求速率', formatIoRate(io.readMergeRate, '次/s'), formatIoRate(io.writeMergeRate, '次/s')],
                        ['合并请求比例', formatIoDetail(io.readMergeRatio, '%'), formatIoDetail(io.writeMergeRatio, '%')]
                    ];
                    const cellStyle = ' style="text-align:right; white-space:nowrap; padding-left:12px;"';
                    const table = '<table style="width:100%; border-collapse:collapse; font:inherit;"><tbody>' +
                        '<tr><td><b>读写统计</b></td><td' + cellStyle + '><b>读取</b></td><td' + cellStyle + '><b>写入</b></td></tr>' +
                        rows.map(row => '<tr><td style="white-space:nowrap;">' + row[0] + '</td><td' + cellStyle + '>' + row[1] +
                            '</td><td' + cellStyle + '>' + row[2] + '</td></tr>').join('') + '</tbody></table>';
                    const divider = '<div style="border-top:1px solid currentColor; opacity:0.25; margin:5px 0;"></div>';
                    const discard = io.discard || {};
                    const flush = io.flush || {};
                    const mergeRatio = formatIoDetail(discard.mergeRatio, '%');
                    const details = tip.join('<br>') + divider + table + divider +
                        '<b>数据块释放 (Discard)</b><br>' +
                        'IOPS: ' + formatIoRate(discard.iops) + ' | 平均延迟: ' + formatIoDetail(discard.latency, 'ms') + '<br>' +
                        '处理速率: ' + formatIoDetail(discard.speed, 'MiB/s') + ' | 平均请求大小: ' + formatIoDetail(discard.size, 'KiB') + '<br>' +
                        '合并请求: ' + formatIoRate(discard.mergeRate, '次/s') + ' (' + mergeRatio + ')' + divider +
                        '<b>写入缓存刷写 (Flush)</b><br>' +
                        'IOPS: ' + formatIoRate(flush.iops) + ' | 平均延迟: ' + formatIoDetail(flush.latency, 'ms');

                    return 'I/O: <span style="cursor:help; white-space:nowrap;" data-qtip="' + Ext.String.htmlEncode(details) + '">' +
                        '读取 ' + formatIo(io.readSpeed, 'MiB/s', colorizeIoSpeed) + ' (' + formatIo(io.readLatency, 'ms', colorizeIoLatency) + ')' +
                        ' | 写入 ' + formatIo(io.writeSpeed, 'MiB/s', colorizeIoSpeed) + ' (' + formatIo(io.writeLatency, 'ms', colorizeIoLatency) + ')' +
                        ' <i class="fa fa-info-circle info-blue"></i></span>';
                }
                if (typeof value === 'string' && value.length > 0) {
                    value = value.replace(/Â/g, '');
                    let data = [];
                    let nvmeNumber = -1;

                    let nvmes = value.matchAll(/(^(?:Model|Serial Number:|Firmware Version:|NVMe Version:|PCIe Link:|PCIe Max Link:|Number of Namespaces:|Total|Namespace|Temperature:|Available Spare:|Available Spare Threshold:|Percentage|Data|Power|Unsafe|Critical Warning:|Media and Data Integrity Errors:|Error Information Log Entries:|NVMe IO:)[\s\S]*)+/gm);

                    for (const nvme of nvmes) {
                        if (nvmeNumber === -1 || /Model Number:/.test(nvme[1])) {
                            nvmeNumber++; 
                            data[nvmeNumber] = {
                                Models: [],
                                PCIe_Links: [],
                                NVMe_Versions: [],
                                Serials: [],
                                Firmwares: [],
                                Critical_Warnings: [],
                                Integrity_Errors: [],
                                Error_Log_Entries: [],
                                Capacitys: [],
                                Device_Info: parseNvmeDeviceInfo(nvme[1]),
                                Temperatures: [],
                                Available_Spares: [],
                                Available_Spare_Thresholds: [],
                                Useds: [],
                                Reads: [],
                                Writtens: [],
                                Cycles: [],
                                Hours: [],
                                Shutdowns: []
                            };
                        }

                        let Models = nvme[1].matchAll(/^Model Number: *([ \S]*)$/gm);
                        for (const Model of Models) {
                            data[nvmeNumber]['Models'].push(Model[1]);
                        }

                        let PCIe_Links = nvme[1].matchAll(/^PCIe Link: *(.*)$/gm);
                        for (const PCIe_Link of PCIe_Links) {
                            data[nvmeNumber]['PCIe_Links'].push(PCIe_Link[1].trim());
                        }

                        let NVMe_Versions = nvme[1].matchAll(/^NVMe Version: *(.*)$/gm);
                        for (const NVMe_Version of NVMe_Versions) {
                            data[nvmeNumber]['NVMe_Versions'].push(NVMe_Version[1].trim());
                        }

                        let Serials = nvme[1].matchAll(/^Serial Number: *(.*)$/gm);
                        for (const Serial of Serials) {
                            data[nvmeNumber]['Serials'].push(Serial[1].trim());
                        }

                        let Firmwares = nvme[1].matchAll(/^Firmware Version: *(.*)$/gm);
                        for (const Firmware of Firmwares) {
                            data[nvmeNumber]['Firmwares'].push(Firmware[1].trim());
                        }

                        let Critical_Warnings = nvme[1].matchAll(/^Critical Warning: *(.*)$/gm);
                        for (const Critical_Warning of Critical_Warnings) {
                            data[nvmeNumber]['Critical_Warnings'].push(Critical_Warning[1].trim());
                        }

                        let Integrity_Errors = nvme[1].matchAll(/^Media and Data Integrity Errors: *([ \S]*)$/gm);
                        for (const Integrity_Error of Integrity_Errors) {
                            data[nvmeNumber]['Integrity_Errors'].push(Integrity_Error[1]);
                        }

                        let Error_Log_Entries = nvme[1].matchAll(/^Error Information Log Entries: *(.*)$/gm);
                        for (const Error_Log_Entry of Error_Log_Entries) {
                            data[nvmeNumber]['Error_Log_Entries'].push(Error_Log_Entry[1].trim());
                        }

                        const Capacity = getNvmeCapacity(nvme[1], data[nvmeNumber].Device_Info);
                        if (Capacity) {
                            data[nvmeNumber]['Capacitys'].push(Capacity);
                        }

                        let Temperatures = nvme[1].matchAll(/^Temperature: *([\d]*)[ \S]*$/gm);
                        for (const Temperature of Temperatures) {
                            data[nvmeNumber]['Temperatures'].push(Temperature[1]);
                        }

                        let Available_Spares = nvme[1].matchAll(/^Available Spare: *([\d]*%)[ \S]*$/gm);
                        for (const Available_Spare of Available_Spares) {
                            data[nvmeNumber]['Available_Spares'].push(Available_Spare[1]);
                        }

                        let Available_Spare_Thresholds = nvme[1].matchAll(/^Available Spare Threshold: *(.*)$/gm);
                        for (const Available_Spare_Threshold of Available_Spare_Thresholds) {
                            data[nvmeNumber]['Available_Spare_Thresholds'].push(Available_Spare_Threshold[1].trim());
                        }

                        let Useds = nvme[1].matchAll(/^Percentage Used: *([ \S]*)%$/gm);
                        for (const Used of Useds) {
                            data[nvmeNumber]['Useds'].push(Used[1]);
                        }

                        let Reads = nvme[1].matchAll(/^Data Units Read:[^\[]*\[([ \S]*)\]$/gm);
                        for (const Read of Reads) {
                            data[nvmeNumber]['Reads'].push(Read[1]);
                        }

                        let Writtens = nvme[1].matchAll(/^Data Units Written:[^\[]*\[([ \S]*)\]$/gm);
                        for (const Written of Writtens) {
                            data[nvmeNumber]['Writtens'].push(Written[1]);
                        }

                        let Cycles = nvme[1].matchAll(/^Power Cycles: *([ \S]*)$/gm);
                        for (const Cycle of Cycles) {
                            data[nvmeNumber]['Cycles'].push(Cycle[1]);
                        }

                        let Hours = nvme[1].matchAll(/^Power On Hours: *([ \S]*)$/gm);
                        for (const Hour of Hours) {
                            data[nvmeNumber]['Hours'].push(Hour[1]);
                        }

                        let Shutdowns = nvme[1].matchAll(/^Unsafe Shutdowns: *([ \S]*)$/gm);
                        for (const Shutdown of Shutdowns) {
                            data[nvmeNumber]['Shutdowns'].push(Shutdown[1]);
                        }
                    }

                    let output = '';
                    for (const [i, nvme] of data.entries()) {
                        if (i > 0) output += '<br><br>';

                        const health = getSsdHealth(nvme);

                        output += renderNvmeDeviceInfo(nvme, health);
                        output += '<br>';

                        if (nvme.Useds.length > 0) {
                            for (const nvmeUsed of nvme.Useds) {
                                output += \`寿命: \${colorizeSsdLife(100-Number(nvmeUsed))} \`;
                                if (nvme.Reads.length > 0) {
                                    output += '(';
                                    for (const nvmeRead of nvme.Reads) {
                                        output += \`已读 \${nvmeRead.replace(/ |,/gm, '')}\`;
                                        output += ')';
                                    }
                                }

                                if (nvme.Writtens.length > 0) {
                                    output = output.slice(0, -1);
                                    output += ', ';
                                    for (const nvmeWritten of nvme.Writtens) {
                                        output += \`已写 \${nvmeWritten.replace(/ |,/gm, '')}\`;
                                    }
                                    output += ')';
                                }
                            }
                        }

                        if (nvme.Temperatures.length > 0) {
                            output += ' | ';
                            for (const nvmeTemperature of nvme.Temperatures) {
                                output += \`温度: \${colorizeSsdTemp(nvmeTemperature)}\`;
                            }
                        }

                        output += ' | 负载: ' + formatIo(io.load, '%', colorizeSsdLoad);
                        output += '<br>';

                        output += renderNvmeIo();

                        const powerInfo = [];
                        if (nvme.Cycles.length > 0) {
                            powerInfo.push(\`通电: \${nvme.Cycles[0].replace(/ |,/gm, '')}次\`);
                        }
                        if (nvme.Shutdowns.length > 0) {
                            powerInfo.push(\`不安全断电: \${nvme.Shutdowns[0].replace(/ |,/gm, '')}次\`);
                        }
                        if (nvme.Hours.length > 0) {
                            powerInfo.push(\`累计: \${nvme.Hours[0].replace(/ |,/gm, '')}小时\`);
                        }
                        if (powerInfo.length > 0) {
                            output += \`<br>\${powerInfo.join(' | ')}\`;
                        }

                        output += '<br>' + renderSsdHealth(health);
                    }
                    return output || renderSsdHealth(getSsdHealth({}));

                } else {
                    return '提示: 未安装 NVMe硬盘 或已直通 NVMe 控制器!<br>' +
                        renderSsdHealth(getSsdHealth({}));
                }
            },
        },
EOF
    fi
done

cat >> "$tmpf2" << 'EOF'
        {
            itemId: 'sata_status',
            colspan: 2,
            printBar: false,
            title: gettext('SATA硬盘'),
            textField: 'sata_status',
            renderer: function(value) {
                function colorizeHddTemp(temp) {
                    const tempNum = parseFloat(temp);
                    if (tempNum < 40) return `<span style="color:var(--pve-manager-status-low); font-weight:bold;">${temp}°C</span>`;
                    if (tempNum < 50) return `<span style="color:var(--pve-manager-status-medium); font-weight:bold;">${temp}°C</span>`;
                    return `<span style="color:var(--pve-manager-status-high); font-weight:bold;">${temp}°C</span>`;
                }
                if (value.length > 0) {
                try {
                const jsonData = JSON.parse(value);
                if (jsonData.standy === true) {
                return '休眠中';
                }
                let output = '';
                if (jsonData.model_name) {
                output = `<strong>${jsonData.model_name}</strong><br>`;
                        if (jsonData.temperature?.current !== undefined) {
                        output += `温度: <strong>${colorizeHddTemp(jsonData.temperature.current)}</strong>`;
                        }
                        if (jsonData.power_on_time?.hours !== undefined) {
                        if (output.length > 0) output += ' | ';
                        output += `通电: ${jsonData.power_on_time.hours}小时`;
                        if (jsonData.power_cycle_count) {
                        output += `, 次数: ${jsonData.power_cycle_count}`;
                        }
                        }
                        if (jsonData.smart_status?.passed !== undefined) {
                        if (output.length > 0) output += ' | ';
                        output += 'SMART: ' + (jsonData.smart_status.passed ? '正常' : '警告!');
                        }
                        return output;
                        }
                        } catch (e) {
                        }
                        let outputs = [];
                        let devices = value.matchAll(/(\s*(Model|Device Model|Vendor).*:\s*[\s\S]*?\n){1,2}^User.*\[([\s\S]*?)\]\n^\s*9[\s\S]*?\-\s*([\d]+)[\s\S]*?(\n(^19[0,4][\s\S]*?$){1,2}|\s{0}$)/gm);
                        for (const device of devices) {
                        let devicemodel = '';
                        if (device[1].indexOf("Family") !== -1) {
                        devicemodel = device[1].replace(/.*Model Family:\s*([\s\S]*?)\n^Device Model:\s*([\s\S]*?)\n/m, '$1 - $2');
                        } else if (device[1].match(/Vendor/)) {
                        devicemodel = device[1].replace(/.*Vendor:\s*([\s\S]*?)\n^.*Model:\s*([\s\S]*?)\n/m, '$1 $2');
                        } else {
                        devicemodel = device[1].replace(/.*(Model|Device Model):\s*([\s\S]*?)\n/m, '$2');
                        }
                        let capacity = device[3] ? device[3].replace(/ |,/gm, '') : "未知容量";
                        let powerOnHours = device[4] || "未知";
                        let deviceOutput = '';
                        if (value.indexOf("Min/Max") !== -1) {
                        let devicetemps = device[6]?.matchAll(/19[0,4][\s\S]*?\-\s*(\d+)(\s\(Min\/Max\s(\d+)\/(\d+)\)$|\s{0}$)/gm);
                        for (const devicetemp of devicetemps || []) {
                            deviceOutput = `<strong>${devicemodel}</strong><br>容量: ${capacity} | 已通电: ${powerOnHours}小时 | 温度: <strong>${colorizeHddTemp(devicetemp[1])}</strong>`;
                            outputs.push(deviceOutput);
                        }
                        } else if (value.indexOf("Temperature") !== -1 || value.match(/Airflow_Temperature/)) {
                        let devicetemps = device[6]?.matchAll(/19[0,4][\s\S]*?\-\s*(\d+)/gm);
                        for (const devicetemp of devicetemps || []) {
                        deviceOutput = `<strong>${devicemodel}</strong><br>容量: ${capacity} | 已通电: ${powerOnHours}小时 | 温度: <strong>${colorizeHddTemp(devicetemp[1])}</strong>`;
                        outputs.push(deviceOutput);
                        }
                        } else {
                        if (value.match(/\/dev\/sd[a-z]/)) {
                            deviceOutput = `<strong>${devicemodel}</strong><br>容量: ${capacity} | 已通电: ${powerOnHours}小时 | 提示: 设备存在但未报告温度信息`;
                            outputs.push(deviceOutput);
                        } else {
                            deviceOutput = `<strong>${devicemodel}</strong><br>容量: ${capacity} | 已通电: ${powerOnHours}小时 | 提示: 未检测到温度传感器`;
                            outputs.push(deviceOutput);
                        }
                        }
                        }
                        if (!outputs.length && value.length > 0) {
                        let fallbackDevices = value.matchAll(/(\/dev\/sd[a-z]).*?Model:([\s\S]*?)\n/gm);
                        for (const fallbackDevice of fallbackDevices || []) {
                            outputs.push(`${fallbackDevice[2].trim()}<br>提示: 设备存在但无法获取完整信息`);
                        }
                        }
                        return outputs.length ? outputs.join('<br>') : '提示: 检测到硬盘但无法识别详细信息';
                    } else {
                        return '提示: 未安装 SATA硬盘 或已直通 SATA控制器!';
                }
            }
        },
EOF

tmpf3=$(mktemp /tmp/pve-manager-status.XXXXXX) || exit 1
cat > "$tmpf3" << 'EOF'

        // 從 v0.7.0 開始為後續版本引入自動檢查更新功能
        me.items = me.items.concat({
            xtype: 'pmxInfoWidget',
            itemId: 'pveManagerStatusVersion',
            colspan: 2,
            printBar: false,
            title: '扩展项版本',
            textField: 'pve_manager_status_version',
            renderer: function(version) {
                this.currentVersion = version;
                const versionText = ' | PVE-Manager-Status ' + version +
                    ' <a data-qtip="查看当前版本 Release on Github" href="https://github.com/MiKing233/PVE-Manager-Status/releases/tag/' +
                    encodeURIComponent(version) +
                    '" target="_blank" rel="noopener noreferrer">' +
                    '<i class="fa black fa-chevron-right txt-shadow-hover"></i></a>';
                const state = window.pveManagerStatusReleaseCheck ||
                    (window.pveManagerStatusReleaseCheck = {
                        latest: null,
                        error: false,
                        checking: false,
                        nextCheck: 0,
                    });

                // 僅從用戶端浏览器异步查询, 並根據檢查結果決定快取與重試時間
                if (!state.checking && Date.now() >= state.nextCheck) {
                    state.checking = true;
                    let retryDelay = 60000;

                    fetch('https://api.github.com/repos/MiKing233/PVE-Manager-Status/releases/latest', {
                        signal: AbortSignal.timeout(10000),
                    })
                        .then(response => {
                            if (!response.ok) {
                                if (response.status === 403 || response.status === 429) {
                                    const retryAfterHeader = response.headers.get('Retry-After');
                                    const retryAfterSeconds = Number(retryAfterHeader);
                                    const retryAfter = Number.isFinite(retryAfterSeconds)
                                        ? retryAfterSeconds * 1000
                                        : Date.parse(retryAfterHeader) - Date.now();
                                    const remaining = response.headers.get('X-RateLimit-Remaining');
                                    const reset = Number(response.headers.get('X-RateLimit-Reset'));
                                    const resetTime = remaining === '0' && Number.isFinite(reset)
                                        ? reset * 1000 - Date.now() + 1000
                                        : 0;
                                    retryDelay = Math.max(
                                        600000,
                                        Number.isFinite(retryAfter) ? retryAfter : 0,
                                        Number.isFinite(resetTime) ? resetTime : 0,
                                    );
                                } else if (response.status >= 500 || response.status === 408) {
                                    retryDelay = 300000;
                                } else {
                                    retryDelay = 86400000;
                                }
                                throw new Error('GitHub API request failed');
                            }
                            retryDelay = 300000;
                            return response.json();
                        })
                        .then(release => {
                            if (!/^v\d+\.\d+\.\d+$/.test(release.tag_name)) {
                                throw new Error('Invalid release version');
                            }
                            state.latest = release.tag_name;
                            state.error = false;
                            state.nextCheck = Date.now() + 86400000;
                        })
                        .catch(() => {
                            state.error = true;
                            state.nextCheck = Date.now() + retryDelay;
                        })
                        .finally(() => {
                            state.checking = false;
                            Ext.ComponentQuery.query('#pveManagerStatusVersion').forEach(item => {
                                item.updateValue(item.renderer.call(item, item.currentVersion));
                            });
                        });
                }

                if (!/^v\d+\.\d+\.\d+$/.test(version)) return '版本信息不可用';
                if (state.error) {
                    return '<i class="fa fa-fw fa-lg fa-times-circle critical"></i><span style="color:var(--pve-manager-status-high); font-weight:bold;">检查更新失败</span>' + versionText;
                }
                if (!state.latest) return '<i class="fa fa-fw fa-lg fa-refresh fa-spin"></i>检查更新中...' + versionText;

                const current = version.slice(1).split('.').map(Number);
                const latest = state.latest.slice(1).split('.').map(Number);
                for (let i = 0; i < 3; i++) {
                    if (current[i] < latest[i]) {
                        const url = 'https://github.com/MiKing233/PVE-Manager-Status/releases/tag/' + state.latest;
                        return '<i class="fa fa-fw fa-lg fa-exclamation-circle warning"></i><a href="' + url + '" target="_blank" rel="noopener noreferrer" style="color:var(--pve-manager-status-medium); font-weight:bold;">新版更新可用</a>' + versionText;
                    }
                    if (current[i] > latest[i]) {
                        return '<i class="fa fa-fw fa-lg fa-question-circle faded"></i><span style="color:var(--pve-manager-status-unknown); font-weight:bold;">开发预览版本</span>' + versionText;
                    }
                }
                return '<i class="fa fa-fw fa-lg fa-check-circle good"></i><span style="color:var(--pve-manager-status-low); font-weight:bold;">已是最新版本</span>' + versionText;
            },
        });
EOF

# 查找插入位置
repo_end_line=$(awk "/itemId: 'repositoryStatus'/ { found=1 } found && /^[[:space:]]*}\);/ { print NR; exit }" "$pvemanagerlib")

# 验证插入位置
if ! [[ "$repo_end_line" =~ ^[0-9]+$ ]]; then
    echo "⛔ 在 $pvemanagerlib 中未找到存储库状态项结束位置, 操作终止!"
    rm -f "$tmpf3"
    echo && exit 1
fi

# 应用更改
sed -i "${repo_end_line}r $tmpf3" "$pvemanagerlib"

# 验证修改是否成功
if ! grep -q "itemId: 'pveManagerStatusVersion'" "$pvemanagerlib"; then
    echo "⛔ 检查更新状态项目插入失败!"
    echo && exit 1
fi

rm -f "$tmpf3"

# 计算插入行号
ln=$(sed -n '/pveversion/,+10{/},/{=;q}}' $pvemanagerlib)

# 在实际修改前检查行号是否有效, 若无效则报错退出停止修改
if ! [[ "$ln" =~ ^[0-9]+$ ]]; then
    echo "⛔ 在 $pvemanagerlib 中计算插入位置失败, 操作终止!"
    rm -f "$tmpf2"
    echo -e "⚠️ 锚点'pveversion', 文件可能已更新或与当前版本不兼容"
    echo && exit 1
fi

# 应用更改
sed -i "${ln}r $tmpf2" "$pvemanagerlib"

# 支援跟隨 PVE 當前主題切换配色
cat >> "$pvemanagerlib" << 'EOF'

;(() => {
    const style = document.createElement('style');
    style.id = 'pve-manager-status-colors';
    // Light theme
    style.textContent = `
        :root {
            --pve-manager-status-low: #008000;
            --pve-manager-status-medium: #ffa500;
            --pve-manager-status-high: #ff0000;
            --pve-manager-status-unknown: #888888;
        }
    `;
    // Proxmox Dark
    const darkTheme = document.querySelector('link[rel="stylesheet"][href*="/theme-proxmox-dark.css"]');
    if (darkTheme && !darkTheme.disabled) {
        const darkColors = `
            :root {
                --pve-manager-status-low: #3A7D6A;
                --pve-manager-status-medium: #C28B2C;
                --pve-manager-status-high: #C45B5B;
                --pve-manager-status-unknown: #999999;
            }
        `;
        style.textContent += darkTheme.media
            ? `@media ${darkTheme.media} { ${darkColors} }`
            : darkColors;
    }
    document.head.appendChild(style);
})();
EOF

# 验证修改是否成功
if grep -q "itemId: 'cpupower'" "$pvemanagerlib"; then
    echo "已完成修改: $pvemanagerlib ✅"
else
    echo "⛔ 检查对 $pvemanagerlib 添加的内容未生效!"
    rm -f "$tmpf2"
    echo -e "⚠️ 请检查文件权限或手动检查文件内容"
    echo && exit 1
fi

rm -f "$tmpf2"



# 强制概要页面监控信息右对齐
patch_widgets=(
    "widget.pveDcGuests"
    "widget.pveNodeStatus"
)

for widget_alias in "${patch_widgets[@]}"; do
    # 寻找起始行
    start_line=$(sed -n "/$widget_alias/=" "$pvemanagerlib" | head -n1)

    [ -z "$start_line" ] && echo "错误: 修补点不存在 ($widget_alias) ⛔ " && continue

    # 在目标后20行内寻找关键字
    rel_line=$(sed -n "$((start_line)),+$((20))p" "$pvemanagerlib" \
        | sed -n "/width: '100%'/=" \
        | head -n1)

    [ -z "$rel_line" ] && echo "错误: 未找到关键字 ($widget_alias) ⛔ " && continue

    target_line=$((start_line + rel_line - 1))

    # 检查是否已经存在
    next_line=$(sed -n "$((target_line+1))p" "$pvemanagerlib")

    if echo "$next_line" | grep -q "^[[:space:]]*textAlign: 'right',"; then
        echo "警告: 修补点已存在 ($widget_alias) ⚠️"
        continue
    fi

    # 插入更改
    sed -i "${target_line}a\\$(sed -n "${target_line}s/^\([[:space:]]*\).*/\1/p" "$pvemanagerlib")textAlign: 'right'," "$pvemanagerlib"

done

echo && sleep 0.5

####################   zh-CN 本地化   ####################

echo -e "🌏 正在完善 zh-CN 中文本地化:"

case "$pve_major_ver" in
    "8")
        # PVE 8: 添加缺失的中文翻译项目
        echo -e "正在检查并补全 PVE 8 缺失的中文翻译..."

        PVE8_TRANSLATIONS=(
            '"599449289":["传入"]'
            '"669411099":["发送"]'
        )

        # 前置锚点检查
        if ! grep -q "^__proxmox_i18n_msgcat__ =" "$pve_i18n_CN"; then
            echo -e "⛔ 未找到翻译字典中的锚点 (__proxmox_i18n_msgcat__ =), 操作终止!"
            echo -e "⚠️ 文件可能已更新或与当前版本不兼容."
            echo && exit 1
        fi
        
        # 开始逐条处理翻译项目
        for item in "${PVE8_TRANSLATIONS[@]}"; do
            # 提取哈希值作为唯一检查标识
            hash_id=$(echo "$item" | cut -d'"' -f2)
            # 提取中文翻译文本用于日志输出
            zh_text=$(echo "$item" | cut -d'"' -f4)

            # 首先检查哈希值在字典中是否已经存在
            if grep -q "\"$hash_id\":" "$pve_i18n_CN"; then
                echo -e "已存在 PVE 8 中缺失的中文翻译: [$hash_id] => $zh_text ➡️"
            else
                # 开始执行单次插入
                # 在 }; 前插入一个逗号, 加上当前项目后再闭合 };
                sed -i "/^__proxmox_i18n_msgcat__ =/ s/};$/,${item}\};/" "$pve_i18n_CN"
                
                # 完成后验证插入结果
                if grep -q "\"$hash_id\":" "$pve_i18n_CN"; then
                    echo -e "已添加 PVE 8 中缺失的中文翻译: [$hash_id] => $zh_text ✅"
                else
                    echo -e "未生效 PVE 8 中缺失的中文翻译: [$hash_id] => $zh_text ⛔"
                fi
            fi
        done

        # PVE 8: 补全缺失的fieldTitles
        patch_titles=(
            "netin netout|Incoming Outgoing"
            "diskread diskwrite|Reads Writes"
        )

        for item in "${patch_titles[@]}"; do
            IFS='|' read -r fields_en titles_en <<< "$item"
            read -r f1 f2 <<< "$fields_en"
            read -r t1 t2 <<< "$titles_en"

            fields_anchor="fields: ['$f1', '$f2']"
            titles_insert="fieldTitles: [gettext('$t1'), gettext('$t2')]"

            fields_label="$f1/$f2"

            # 前置锚点检查
            if ! grep -Fq "$fields_anchor" "$pvemanagerlib"; then
                echo -e "⛔ 未找到 $fields_label 的锚点, 操作终止!"
                echo -e "⚠️ 锚点 \"fields: ['$f1', '$f2']\", 文件可能已更新或与当前版本不兼容."
                echo && exit 1
            fi

            # 检查fieldTitles在文件中是否已经存在
            if grep -Fq "$titles_insert" "$pvemanagerlib"; then
                echo -e "$fields_label 图表按钮的中文翻译已被修正, 跳过该步骤 ➡️"
                continue
            fi

            # 执行插入操作
            sed -i "s/^\([[:space:]]*\)fields: \['$f1', '$f2'\],/&\n\1$titles_insert,/" "$pvemanagerlib"

            # 完成后验证插入结果
            if grep -Fq "$titles_insert" "$pvemanagerlib"; then
                echo -e "已添加 PVE 8 中缺失的字段标题: $fields_label => $t1/$t2 ✅"
            else
                echo -e "未生效 PVE 8 中缺失的字段标题: $fields_label => $t1/$t2 ⛔"
            fi
        done
        ;;
    "9")
        # PVE 9: 添加缺失的中文翻译项目
        echo -e "正在检查并补全 PVE 9 缺失的中文翻译..."

        PVE9_TRANSLATIONS=(
            '"1208454600":["平均值"]'
            '"1653956129":["最大值"]'
            '"871356310":["服务器负载"]'
            '"1299201244":["网络流量"]'
            '"755456338":["CPU 压力停滞"]'
            '"858045066":["IO 压力停滞"]'
            '"431218371":["内存压力停滞"]'
            '"1102487829":["内存使用率"]'
            '"517429357":["主机内存使用量"]'
            '"1075229421":["主机内存使用量"]'
        )

        # 全局前置检查：确保翻译字典的锚点行确实存在
        if ! grep -q "^__proxmox_i18n_msgcat__ =" "$pve_i18n_CN"; then
            echo -e "⛔ 未找到翻译字典中的锚点 (__proxmox_i18n_msgcat__ =), 操作终止!"
            echo -e "⚠️ 文件可能已更新或与当前版本不兼容."
            echo && exit 1
        fi
        
        # 开始逐条处理翻译项目
        for item in "${PVE9_TRANSLATIONS[@]}"; do
            # 提取哈希值作为唯一检查标识
            hash_id=$(echo "$item" | cut -d'"' -f2)
            # 提取中文翻译文本用于日志输出
            zh_text=$(echo "$item" | cut -d'"' -f4)

            # 首先检查哈希值在字典中是否已经存在
            if grep -q "\"$hash_id\":" "$pve_i18n_CN"; then
                echo -e "已存在 PVE 9 中缺失的中文翻译: [$hash_id] => $zh_text ➡️"
            else
                # 开始执行单次插入
                # 在 }; 前插入一个逗号, 加上当前项目后再闭合 };
                sed -i "/^__proxmox_i18n_msgcat__ =/ s/};$/,${item}\};/" "$pve_i18n_CN"
                
                # 完成后验证插入结果
                if grep -q "\"$hash_id\":" "$pve_i18n_CN"; then
                    echo -e "已添加 PVE 9 中缺失的中文翻译: [$hash_id] => $zh_text ✅"
                else
                    echo -e "未生效 PVE 9 中缺失的中文翻译: [$hash_id] => $zh_text ⛔"
                fi
            fi
        done
        ;;
    *)
        echo -e "⚠️ 不支持的PVE版本 ($pvever) 跳过 zh-CN 本地化."
        ;;
esac

echo && sleep 0.5

####################   调整页面高度   ####################

echo -e "🎚️ 正在动态调整修改后的页面高度:"

# 基于模型: 每行内容 17px, 每个模块段落间额外 7px 间距
calculate_height_increase() {
    local total_lines=0
    local module_count=0

    # itemId:cpupower(CPU能耗): 固定1行
    total_lines=$((total_lines + 1))
    module_count=$((module_count + 1))

    # itemId:cpufreq(CPU频率): 固定1行
    total_lines=$((total_lines + 1))
    module_count=$((module_count + 1))

    # itemId:sensors(传感器): 主信息固定1行
    total_lines=$((total_lines + 1))
    module_count=$((module_count + 1))
    # 使用 sensors 命令输出根据核心数量计算额外行数
    local core_temp_count=$(sudo sensors 2>/dev/null | grep -c '^Core')
    if [ "$core_temp_count" -gt 1 ]; then
        local sensor_core_lines=$(((core_temp_count + 4 - 1) / 4))
        total_lines=$((total_lines + sensor_core_lines))
    fi

    # itemId:corefreq(核心频率): 无固定行
    module_count=$((module_count + 1))
    # 根据 /proc/cpuinfo 输出的线程数量计算额外行数
    local thread_count=$(grep -c ^processor /proc/cpuinfo)
    if [ "$thread_count" -gt 0 ]; then
        local core_freq_lines=$(((thread_count + 4 - 1) / 4))
        total_lines=$((total_lines + core_freq_lines))
    fi

    # itemId:nvme-status(NVMe硬盘): 固定5行每个
    local nvme_count=0
    local x
    for x in {0..9}; do
        if [ -c "/dev/nvme${x}" ]; then
            nvme_count=$((nvme_count + 1))
        fi
    done
    if [ "$nvme_count" -gt 0 ]; then
        local nvme_lines=$((nvme_count * 5))
        total_lines=$((total_lines + nvme_lines))
        module_count=$((module_count + nvme_count))
    fi

    # itemId:sata_status(SATA硬盘): 无固定行
    module_count=$((module_count + 1))
    local sata_count=$(lsblk -d -o NAME | grep -c 'sd[a-z]')
    if [ "$sata_count" -gt 0 ]; then
        # 第1个SATA硬盘占2行, 后续每个占3行(含1行间距)
        local sata_lines=$((2 + (sata_count - 1) * 3))
        total_lines=$((total_lines + sata_lines))
    else
        # 不存在SATA硬盘时, 占用1行显示提示信息
        total_lines=$((total_lines + 1))
    fi

    # itemId:pveManagerStatusVersion(版本更新): 固定1行
    total_lines=$((total_lines + 1))
    module_count=$((module_count + 1))

    # 根据模型计算总高度增量: (行数 * 17px) + (模块数 * 7px)
    local height_increase=$((total_lines * 17 + module_count * 7))
    echo $height_increase
}

# 获取计算出的高度增量
height_increase=$(calculate_height_increase)

# 基于基础高度(350px)计算新高度
new_height=$((350 + height_increase))

# 使用 sed 命令定位并更新 PVE.node.StatusView 的 height 属性
sed -i -E "/Ext.define\('PVE.node.StatusView'/,/height:/{s/height: *[0-9]+,/height: $new_height,/}" "$pvemanagerlib"
echo "页面高度经计算模型已动态调整为 ${new_height}px ✅"

echo && sleep 0.5

####################   修改全部完成后重启服务   ####################

text="🔁 正在重启 pveproxy.service:"

timeout 10s systemctl restart pveproxy.service &> /dev/null &
pid=$!

spinner "$pid" "$text"

wait "$pid"
restart_status=$?
if [ $restart_status -ne 0 ]; then
    if [ $restart_status -eq 124 ]; then
        echo -e "\n⛔ 重启服务 pveproxy.service 超时 (timeout 10s)"
    else
        echo -e "\n⛔ 重启服务 pveproxy.service 失败 ($restart_status)"
    fi
    echo -e "\n⚠️ 请检查服务状态信息以排查问题\n"
    systemctl status pveproxy.service --no-pager
    echo && exit 1
fi
echo "已完成 ✅" && sleep 0.5

####################   Rollback 命令生成   ####################

rollback_commands=()

for file in "$nodes" "$pvemanagerlib" "$pve_i18n_CN"; do
    if ! cmp -s "$file" "${file}.${pvever}.bak"; then
        rollback_commands+=("cp '${file}.${pvever}.bak' '$file'")
    fi
done

echo -e "\n✅ 修改完成, 如需回滚本次修改请执行以下命令:\n"

if [ ${#rollback_commands[@]} -gt 0 ]; then
    printf -v rollback_cmd '%s && ' "${rollback_commands[@]}"
    echo "${rollback_cmd}systemctl restart pveproxy.service"
else
    echo -e "♻️ 在本次修改中文件内容均未发生变更."
fi

echo -e "\n♻️ 请使用 Ctrl + Shift + R 刷新浏览器 Proxmox VE Web 管理页面缓存\n"
