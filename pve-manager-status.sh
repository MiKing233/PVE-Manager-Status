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

        # 按實體封裝編號彙整頻率範圍, 保留無法辨識封裝的讀數供全機統計
        use List::Util ();
        my %pms_limits;
        for my $row (`LC_ALL=C lscpu --physical --parse=SOCKET,MINMHZ,MAXMHZ`) {
            next unless $row =~ /^(\d+|-),([^,]*),([^,\r\n]*)$/;
            my ($socket, $low, $high) = ($1, $2, $3);
            push @{$pms_limits{$socket}->{min}}, $low;
            push @{$pms_limits{$socket}->{max}}, $high;
        }

        # 標記缺失的上下限, 避免合併時把部分讀數當成全機範圍
        my $cpufreqs = '';
        for my $socket (sort keys %pms_limits) {
            for my $side (qw(min max)) {
                my $values = $pms_limits{$socket}->{$side};
                my $mhz = '--';
                unless (grep { !/^\d+(?:\.\d+)?$/ || $_ <= 0 } @$values) {
                    $mhz = $side eq 'min' ? List::Util::min(@$values) : List::Util::max(@$values);
                }
                $cpufreqs .= "CPU $socket $side MHz: $mhz\n";
            }
        }

        # 保留邏輯 CPU 及實體封裝編號, 供前端配對執行緒和計算平均頻率
        my $threadfreqs = `grep -Ei '^(processor|cpu MHz|physical id)[[:blank:]]*:' /proc/cpuinfo`;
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

        my $pms_nvme_namespaces = sub {
            my ($controller) = @_;
            # 透過控制器的 sysfs 目錄枚舉 Linux 可見的 Namespace
            my %devices;
            my $complete = 1;
            my $dir = "/sys/class/nvme/$controller";
            if (opendir my $dh, $dir) {
                for my $name (sort readdir $dh) {
                    if ($name =~ /^nvme[0-9]+c[0-9]+n[0-9]+$/) {
                        $complete = 0; # Native Multipath 需獨立處理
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

            $complete = 0 unless keys %devices;
            return {devices => \%devices, complete => $complete};
        };

        my %pms_namespaces;
        my %pms_diskseq;
        for my $controller (map { "nvme$_" } 0..9) {
            next unless -c "/dev/$controller";
            my $info = $pms_namespaces{$controller} = $pms_nvme_namespaces->($controller);
            my $devices = $info->{devices};
            for my $id (keys %$devices) {
                my $name = $devices->{$id};
                # 避免重複統計共用的區塊裝置
                if (exists $pms_diskseq{$name}) {
                    $pms_diskseq{$name} = undef;
                    next;
                }
                my $seq = $pms_read_line->("/sys/block/$name/diskseq");
                $pms_diskseq{$name} = defined($seq) && $seq =~ /^[0-9]+$/
                    ? [$controller, $id, $seq] : undef;
            }
        }

        my $pms_boot = $pms_read_line->('/proc/sys/kernel/random/boot_id');

        my $pms_time = eval {
            require Time::HiRes;
            sprintf('%.0f', Time::HiRes::clock_gettime(Time::HiRes::CLOCK_MONOTONIC()) * 1000000);
        };

        if (defined($pms_boot) && $pms_boot =~ /^[0-9a-f-]{36}$/ && defined($pms_time) && open(my $stats, '<', '/proc/diskstats')) {
            while (my $line = <$stats>) {
                my (undef, undef, $name, @fields) = split ' ', $line;
                next unless defined($name) && defined($pms_diskseq{$name});
                my ($controller, $id, $expected_seq) = @{$pms_diskseq{$name}};
                my $seq = $pms_read_line->("/sys/block/$name/diskseq");
                my $nsid = $pms_read_line->("/sys/class/nvme/$controller/$name/nsid");
                next unless defined($seq) && $seq eq $expected_seq && defined($nsid) && $nsid eq $id;

                # 個別計數器無效時仍保留原有欄位位置
                my @counters = map { /^[0-9]+$/ ? $_ : '-' } @fields;
                $pms_io_samples{$controller}{$id} = join(' ', 'NVMe IO:', $id, $seq, $name, @counters) . "\n";
            }
            close $stats;
        }

        my $pms_nvme_io = sub {
            my ($controller) = @_;
            return '' unless $controller =~ /^nvme[0-9]+$/ && -c "/dev/$controller";
            my $namespaces = $pms_namespaces{$controller} // {devices => {}, complete => 0};
            my $output = '';
            if (defined($pms_boot) && $pms_boot =~ /^[0-9a-f-]{36}$/ && defined($pms_time)) {
                $output .= join(' ', 'NVMe IO: sample', $pms_boot, $pms_time) . "\n";
            }
            for my $id (sort { $a <=> $b } keys %{$namespaces->{devices}}) {
                # 採樣資料缺失時仍保留對應的 Namespace 分組
                $output .= $pms_io_samples{$controller}{$id} // "NVMe IO: $id unavailable\n";
            }
            return $output;
        };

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

            my $namespaces = $pms_namespaces{$controller} // {devices => {}, complete => 0};
            my %devices = %{$namespaces->{devices}};
            my $complete = $namespaces->{complete};
            my @ids = sort { $a <=> $b } keys %devices;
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
        my \$nvme${x}_io = \$pms_nvme_io->('nvme${x}');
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
                const {colorizeCpuMode, metrics} = PVEManagerStatus;
                const lines = typeof value === 'string' ? value.split('\n') : [];
                const mode = (lines[0] || '').trim().split(/\s+/)[0];
                const power = (lines[1] || '').trim().split(/\s+/)[0];
                const valid = /^\d+(?:\.\d+)?$/.test(power);
                const watts = metrics.cpuPower.animate(this, 'cpu-power', valid ? power : '--');
                return `CPU电源模式: ${colorizeCpuMode(mode)} | CPU功耗: ${watts}`;
            }
        },
        {
            itemId: 'cpufreq',
            colspan: 2,
            printBar: false,
            title: gettext('CPU频率'),
            textField: 'cpufreq',
            renderer:function(value){
                return PVEManagerStatus.renderCpuFrequencies(this, value);
            }
        },
        {
            itemId: 'sensors',
            colspan: 2,
            printBar: false,
            title: gettext('传感器'),
            textField: 'sensors',
            renderer: function(value) {
                const {cpuTemp, gpuTemp, acpiTemp, pchTemp} = PVEManagerStatus.metrics;
                const animate = PVEManagerStatus.numericBatch(this);

                // 缺少整份感測器資料時仍保留風扇欄位
                value = typeof value === 'string' ? value.replace(/Â/g, '').replace(/\r\n/g, '\n') : '';
                const blocks = value.split(/(?:^|\n)(?:[ \t]*\n)+/);
                const sensorData = {
                    cpu: [],
                    gpu: [],
                    acpi: [],
                    pch: [],
                    fans: {
                        cpu: [],
                        motherboard: [],
                        pump: [],
                        system: []
                    }
                };

                // 以晶片名稱及原始標籤識別感測器, 避免顯示順序變動時混用讀數
                const counts = new Map();
                function reading(chip, label, text) {
                    const key = `${chip}:${label.trim()}`;
                    counts.set(key, (counts.get(key) || 0) + 1);
                    return {key, text};
                }

                function collectTemps(block, chip, pattern, temps) {
                    for (const [, label, temp] of block.matchAll(pattern)) {
                        temps.push(reading(chip, label, temp.replace(/^\+/, '')));
                    }
                }

                const tempPattern = /^(temp\d+):[ \t]*([+-]?\d+(?:\.\d+)?)[ \t]*°C/gm;
                for (const block of blocks) {
                    const chip = block.split('\n', 1)[0];
                    if (/^(?:coretemp-isa|k10temp-pci)-[0-9a-fA-F]{4}$/.test(chip)) {
                        const cpu = {
                            chip: chip,
                            id: null,
                            packages: [],
                            cores: []
                        };
                        if (chip.startsWith('coretemp-isa-')) {
                            const packageId = block.match(/^Package id (\d+):/m);
                            if (packageId) cpu.id = Number(packageId[1]);
                        }
                        collectTemps(block, chip, /^(Package id \d+|Tctl):[ \t]*([+-]?\d+(?:\.\d+)?)[ \t]*°C/gm, cpu.packages);
                        for (const core of block.matchAll(/^Core (\d+):[ \t]*([+-]?\d+(?:\.\d+)?)[ \t]*°C/gm)) {
                            cpu.cores.push({
                                id: Number(core[1]),
                                temp: reading(chip, `Core ${core[1]}`, core[2].replace(/^\+/, ''))
                            });
                        }
                        sensorData.cpu.push(cpu);
                    } else if (/^amdgpu-pci-\w+$/.test(chip)) {
                        collectTemps(block, chip, /^(edge):[ \t]*([+-]?\d+(?:\.\d+)?)[ \t]*°C/gm, sensorData.gpu);
                    } else if (/^acpitz-acpi-\d+$/.test(chip)) {
                        collectTemps(block, chip, tempPattern, sensorData.acpi);
                    } else if (/^pch_[a-z0-9_]+-virtual-\d+$/.test(chip)) {
                        collectTemps(block, chip, tempPattern, sensorData.pch);
                    } else if (/^(?:[a-zA-Z]{2,3}\d{4}|dell_smm)-isa-\w{4}$/.test(chip)) {
                        const fans = sensorData.fans;
                        for (const fan of block.matchAll(/^([^:\n]+):[ \t]*(\d+)[ \t]+RPM\b/gm)) {
                            const label = fan[1].toLowerCase();
                            const speed = Number(fan[2]);
                            const rpm = reading(chip, fan[1], String(speed));
                            if (!Number.isSafeInteger(speed) || speed <= 0) continue;

                            if (label.includes('pump') || label.includes('opt')) {
                                fans.pump.push(rpm);
                            } else if (label.includes('cpu') || label.includes('processor')) {
                                fans.cpu.push(rpm);
                            } else if (label.includes('motherboard')) {
                                fans.motherboard.push(rpm);
                            } else {
                                fans.system.push(rpm);
                            }
                        }
                    }
                }
                const { cpu: cpuData, gpu: gpuTemps, acpi: acpiTemps, pch: pchTemps, fans } = sensorData;
                cpuData.sort((a, b) => a.chip.localeCompare(b.chip));
                const usedCpuIds = new Set(cpuData.filter(cpu => cpu.id !== null).map(cpu => cpu.id));
                let nextCpuId = 0;
                for (const cpu of cpuData) {
                    if (cpu.id !== null) continue;
                    while (usedCpuIds.has(nextCpuId)) nextCpuId++;
                    cpu.id = nextCpuId++;
                }
                cpuData.sort((a, b) => a.id - b.id);

                // 同一晶片的重名讀數無法可靠配對, 僅對這些讀數使用靜態渲染
                const render = metric => ({key, text}) => counts.get(key) === 1
                    ? animate(metric, key, text) : metric.render(text);
                const renderCpuTemp = render(cpuTemp);

                // 依當前節點的拓撲顯示 CPU 編號, 避免個別感測器缺失時改名
                const multiCpu = PVEManagerStatus.hasMultipleCpus(this, cpuData.length);

                const mainItems = [];
                for (const cpu of cpuData) {
                    for (const packageTemp of cpu.packages) {
                        const label = multiCpu ? `CPU ${cpu.id}` : 'CPU';
                        mainItems.push(`${label}: ${renderCpuTemp(packageTemp)}`);
                    }
                }
                if (gpuTemps.length > 0) {
                    mainItems.push(`核显: ${gpuTemps.map(render(gpuTemp)).join(', ')}`);
                }
                if (acpiTemps.length > 0) {
                    mainItems.push(`主板: ${acpiTemps.map(render(acpiTemp)).join(', ')}`);
                }
                if (pchTemps.length > 0) {
                    mainItems.push(`PCH: ${pchTemps.map(render(pchTemp)).join(', ')}`);
                }
                mainItems.push(`风扇: ${animate.fans(fans, counts)}`);

                const lines = [mainItems.join(' | ')];
                for (const cpu of cpuData) {
                    if (cpu.cores.length <= 1) continue;
                    for (let i = 0; i < cpu.cores.length; i += 4) {
                        const prefix = multiCpu && i === 0 ? `CPU ${cpu.id} / ` : '';
                        lines.push(prefix + cpu.cores.slice(i, i + 4).map(core =>
                            `核心 ${core.id}: ${renderCpuTemp(core.temp)}`
                        ).join(' | '));
                    }
                }

                return lines.join('<br>');
            }
        },
        {
            itemId: 'corefreq',
            colspan: 2,
            printBar: false,
            title: gettext('核心频率'),
            textField: 'cpufreq',
            renderer: function(value) {
                const {cpuFreq} = PVEManagerStatus.metrics;
                const animate = PVEManagerStatus.numericBatch(this);

                const {frequencies, identified} = PVEManagerStatus.cpuFrequencies(value);
                if (frequencies.length === 0) {
                    return '无法获取CPU频率信息';
                }

                const groupedFreqs = [];
                for (let i = 0; i < frequencies.length; i += 4) {
                    const group = frequencies.slice(i, i + 4).map(({id, mhz}, offset) => {
                        const thread = identified ? id + 1 : i + offset + 1;
                        const freq = mhz === null ? null : Math.trunc(mhz);
                        const reading = identified ? animate(cpuFreq, `cpu:${id}`, freq) : cpuFreq.render(freq);
                        return `线程 ${thread}: ${reading}`;
                    });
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
                const {metrics, colorizeStatus: colorizeSsdHealth, renderPercentBar} = PVEManagerStatus;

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
                        ['总容量: ' + format(capacity), '命名空间数量 (Namespace): ' + format(info.count)].join('<br>')
                    ];

                    for (const ns of info.namespaces) {
                        const cap = ns.capacity;
                        const used = ns.used;
                        const valid = cap && cap.bytes > 0n && used && used.bytes <= cap.bytes;
                        const pct = valid ? Number((used.bytes * 10000n + cap.bytes / 2n) / cap.bytes) / 100 : null;
                        const usage = renderPercentBar(pct, metrics.nsUsage);
                        const amount = cap ? (valid && used.unit.toUpperCase() !== cap.unit.toUpperCase()
                            ? used.amount + ' ' + used.unit + ' / ' + cap.amount + ' ' + cap.unit
                            : (valid ? used.amount : '--') + ' / ' + cap.amount + ' ' + cap.unit) : '-- / --';
                        const rows = [
                            '命名空间' + ns.id + ' 使用量: ' + encode(amount) + ' [' + usage.label + ']',
                            usage.bar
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
                            colorizeSsdHealth('低于硬盘所支持的最大速率 ' + maximum.text, 'warning'));
                    }
                    groups.push(link.join('<br>'));
                    groups.push(['序列号: ' + format(nvme.Serials[0]), '固件版本: ' + format(nvme.Firmwares[0])].join('<br>'));

                    return '型号: <span style="cursor:help; white-space:nowrap;" data-qwidth="260" data-qtip="' +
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

                function calculateNvmeIo(get, elapsed) {
                    // get() 僅匯總所需計數器均有效的 Namespace
                    const rate = (index, scale = 1) => {
                        const values = get(index);
                        return values && elapsed ? Number(values[0]) / scale / elapsed : null;
                    };
                    const average = (totalIndex, countIndex, scale = 1) => {
                        const values = get(totalIndex, countIndex);
                        return values ? (values[1] === 0n ? 0 : Number(values[0]) / scale / Number(values[1])) : null;
                    };
                    const mergeRatio = (mergeIndex, countIndex) => {
                        const values = get(mergeIndex, countIndex);
                        if (!values) return null;
                        const total = values[0] + values[1];
                        return total === 0n ? 0 : Number(values[0]) * 100 / Number(total);
                    };
                    const inFlight = get(8);
                    const readIops = rate(0);
                    const writeIops = rate(4);
                    return {
                        readSpeed: rate(2, 2048), writeSpeed: rate(6, 2048),
                        readLatency: average(3, 0), writeLatency: average(7, 4),
                        readIops, writeIops,
                        totalIops: readIops === null || writeIops === null ? null : readIops + writeIops,
                        readSize: average(2, 0, 2), writeSize: average(6, 4, 2),
                        readMergeRate: rate(1), writeMergeRate: rate(5),
                        readMergeRatio: mergeRatio(1, 0), writeMergeRatio: mergeRatio(5, 4),
                        queue: rate(10, 1000), inFlight: inFlight ? Number(inFlight[0]) : null,
                        discard: {
                            iops: rate(11), latency: average(14, 11), speed: rate(13, 2048),
                            size: average(13, 11, 2), mergeRate: rate(12), mergeRatio: mergeRatio(12, 11)
                        },
                        flush: {iops: rate(15), latency: average(16, 15)}
                    };
                }

                function getNvmeIo(value, field) {
                    const raw = typeof value === 'string' ? value : '';
                    const window = raw.match(/^NVMe IO: sample ([0-9a-f-]{36}) ([0-9]+)$/m);
                    const expected = raw.match(/^Namespace IDs: ([1-9][0-9]*(?: [1-9][0-9]*)*)$/m);
                    const ids = expected ? expected[1].split(' ').map(Number) : [];
                    const validId = id => Number.isSafeInteger(id) && id > 0 && id <= 0xFFFFFFFE;
                    const records = new Map();
                    let incomplete = !expected || ids.some(id => !validId(id)) || new Set(ids).size !== ids.length;
                    for (const id of ids) {
                        if (validId(id)) records.set(id, null);
                    }
                    const seen = new Set();
                    for (const record of raw.matchAll(/^NVMe IO: ([1-9][0-9]*) ([^\r\n]+)$/gm)) {
                        const id = Number(record[1]);
                        if (!validId(id) || (expected && !records.has(id))) {
                            incomplete = true;
                            continue;
                        }
                        if (seen.has(id)) {
                            records.set(id, null);
                            incomplete = true;
                            continue;
                        }
                        seen.add(id);
                        const sample = record[2].match(/^([0-9]+) (nvme[0-9]+n[0-9]+)(?: ([^\r\n]+))?$/);
                        if (!sample || !window) {
                            records.set(id, null);
                            continue;
                        }
                        const fields = (sample[3] || '').split(' ');
                        const counters = Array.from({length: 17}, (_, i) => /^[0-9]+$/.test(fields[i] ?? '') ? BigInt(fields[i]) : null);
                        records.set(id, {identity: sample[1] + ':' + sample[2], counters});
                    }
                    // 排除重複的區塊裝置名稱，包含異常 API 資料
                    const devices = new Map();
                    for (const [id, sample] of records) {
                        if (!sample) continue;
                        const name = sample.identity.split(':')[1];
                        if (devices.has(name)) {
                            records.set(devices.get(name), null);
                            records.set(id, null);
                            incomplete = true;
                        } else {
                            devices.set(name, id);
                        }
                    }

                    const boot = window ? window[1] : null;
                    const time = window ? BigInt(window[2]) : null;
                    const previous = field.pmsNvmeIo;
                    const sameBoot = boot !== null && previous && previous.boot === boot;
                    if (sameBoot && time <= previous.time) return previous.result;
                    const interval = sameBoot ? Number(time - previous.time) / 1000000 : null;
                    const elapsed = interval > 0 && interval <= 10 ? interval : null;
                    const namespaces = [];
                    const deltas = [];
                    let pending = false;
                    let comparable = false;
                    for (const [id, sample] of Array.from(records).sort((a, b) => a[0] - b[0])) {
                        const old = sameBoot ? previous.records.get(id) : null;
                        const matched = elapsed !== null && sample && old && sample.identity === old.identity;
                        const current = Array(17).fill(null);
                        if (!sample) {
                            incomplete = true;
                        } else {
                            if (sample.counters.some(n => n === null)) incomplete = true;
                            current[8] = sample.counters[8]; // 即時數值，無需歷史採樣資料
                            if (matched) {
                                comparable = true;
                                for (let i = 0; i < current.length; i++) {
                                    if (i === 8) continue;
                                    const before = old.counters[i];
                                    const after = sample.counters[i];
                                    if (before !== null && after !== null && after >= before) current[i] = after - before;
                                    else incomplete = true;
                                }
                            } else {
                                pending = true;
                            }
                        }
                        deltas.push(current);
                        const get = (...indices) => indices.every(i => current[i] !== null) ? indices.map(i => current[i]) : null;
                        const load = elapsed !== null && current[9] !== null ? Math.min(100, Number(current[9]) / (elapsed * 10)) : null;
                        namespaces.push({id, load, ...calculateNvmeIo(get, elapsed)});
                    }
                    // 避免新增或恢復採集的 Namespace 混入不同採樣窗口的資料
                    if (pending && comparable) incomplete = true;
                    const sum = (...indices) => {
                        const valid = deltas.filter(counters => indices.every(i => counters[i] !== null));
                        return valid.length ? indices.map(i => valid.reduce((total, counters) => total + counters[i], 0n)) : null;
                    };
                    const summary = calculateNvmeIo(sum, elapsed);
                    const loads = namespaces.map(ns => ns.load).filter(Number.isFinite);
                    summary.load = loads.length ? Math.max(...loads) : null;
                    // 任一讀寫方向的 IOPS 缺失時，仍保留另一方向的有效數據
                    summary.totalIops = summary.readIops === null && summary.writeIops === null ? null
                        : (summary.readIops ?? 0) + (summary.writeIops ?? 0);
                    const result = {
                        namespaces, summary, elapsed: comparable ? elapsed : null,
                        incomplete: incomplete || !namespaces.length,
                        pending: pending && !comparable
                    };
                    if (window) field.pmsNvmeIo = {boot, time, records, result};
                    else delete field.pmsNvmeIo;
                    return result;
                }

                const io = getNvmeIo(value, this);

                // 等待採樣差值時以灰色 0.00 佔位, 與實測零值及資料缺失分開處理
                function formatIo(value, metric, detail = false) {
                    if (Number.isFinite(value)) return metric.render(value.toFixed(2));
                    const placeholder = io.pending && !io.incomplete ? '0.00' : '--';
                    return colorizeSsdHealth(detail ? '--' : placeholder + metric.unit, 'unknown');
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
                    const summary = io.summary;
                    const speeds = (stats, detail = false) => [
                        formatIo(stats.readSpeed, metrics.ioSpeed, detail),
                        formatIo(stats.writeSpeed, metrics.ioSpeed, detail)
                    ];
                    const latencies = (stats, detail = false) => [
                        formatIo(stats.readLatency, metrics.ioLatency, detail),
                        formatIo(stats.writeLatency, metrics.ioLatency, detail)
                    ];
                    // 概要頁面與 Tooltip 復用相同的匯總數值格式化結果
                    const [readSpeed, writeSpeed] = speeds(summary);
                    const [readLatency, writeLatency] = latencies(summary);
                    const tip = [
                        '<b>NVMe${x} I/O 详情</b>',
                        '采样间隔: ' + formatIoDetail(io.elapsed, 's', 3),
                        '硬盘读写总 IOPS: ' + formatIoRate(summary.totalIops),
                        '平均队列长度: ' + formatIoDetail(summary.queue) + ' | 当前未完成 I/O: ' + formatIoDetail(summary.inFlight, '', 0),
                        '硬盘总读取: ' + readSpeed + ' (' + readLatency + ')',
                        '硬盘总写入: ' + writeSpeed + ' (' + writeLatency + ')'
                    ];
                    if (io.pending) tip.push(colorizeSsdHealth('等待采样，尚未获取有效数据', 'unknown'));
                    if (io.incomplete) tip.push('<i class="fa fa-exclamation-circle warning"></i> ' +
                        colorizeSsdHealth('部分命名空间 I/O 数据缺失，仅统计有效数据。', 'warning'));

                    const divider = '<div style="border-top:1px solid currentColor; opacity:0.25; margin:5px 0;"></div>';
                    const cellStyle = ' style="text-align:right; white-space:nowrap; padding-left:12px;"';
                    const merge = (rate, ratio) => formatIoRate(rate, '次/s') + ' (' + formatIoDetail(ratio, '%') + ')';
                    const groups = [tip.join('<br>')];
                    for (const ns of io.namespaces) {
                        const [readSpeed, writeSpeed] = speeds(ns, true);
                        const [readLatency, writeLatency] = latencies(ns, true);
                        const load = renderPercentBar(ns.load, metrics.ssdLoad);
                        const rows = [
                            ['速度', readSpeed, writeSpeed],
                            ['平均延迟', readLatency, writeLatency],
                            ['IOPS', formatIoRate(ns.readIops), formatIoRate(ns.writeIops)],
                            ['平均请求大小', formatIoDetail(ns.readSize, 'KiB'), formatIoDetail(ns.writeSize, 'KiB')],
                            ['合并请求', merge(ns.readMergeRate, ns.readMergeRatio), merge(ns.writeMergeRate, ns.writeMergeRatio)]
                        ];
                        const table = '<table style="width:100%; table-layout:fixed; border-collapse:collapse; font:inherit;">' +
                            '<colgroup><col style="width:24%;"><col style="width:38%;"><col style="width:38%;"></colgroup><tbody>' +
                            '<tr><td><b>读写统计</b></td><td' + cellStyle + '><b>读取</b></td><td' + cellStyle + '><b>写入</b></td></tr>' +
                            rows.map(row => '<tr><td style="white-space:nowrap;">' + row[0] + '</td><td' + cellStyle + '>' + row[1] +
                                '</td><td' + cellStyle + '>' + row[2] + '</td></tr>').join('') + '</tbody></table>';
                        groups.push('<div style="display:flex; justify-content:space-between; gap:8px;"><b>命名空间(Namespace) ' + ns.id +
                            '</b><span>活跃度: ' + load.label + '</span></div>' + load.bar +
                            '<div style="font-size:85%;">总 IOPS: ' + formatIoRate(ns.totalIops) + ' | 平均队列: ' + formatIoDetail(ns.queue) + ' | 未完成: ' + formatIoDetail(ns.inFlight, '', 0) + '</div>' + table);
                    }
                    const discard = summary.discard;
                    const flush = summary.flush;
                    groups.push('<b>数据块释放 (Discard)</b><br>' +
                        'IOPS: ' + formatIoRate(discard.iops) + ' | 平均延迟: ' + formatIoDetail(discard.latency, 'ms') + '<br>' +
                        '处理速率: ' + formatIoDetail(discard.speed, 'MiB/s') + ' | 平均请求大小: ' + formatIoDetail(discard.size, 'KiB') + '<br>' +
                        '合并请求: ' + merge(discard.mergeRate, discard.mergeRatio));
                    groups.push('<b>写入缓存刷写 (Flush)</b><br>' +
                        'IOPS: ' + formatIoRate(flush.iops) + ' | 平均延迟: ' + formatIoDetail(flush.latency, 'ms'));

                    return 'I/O: <span style="cursor:help; white-space:nowrap;" data-qwidth="300" data-qtip="' + Ext.String.htmlEncode(groups.join(divider)) + '">' +
                        '读取 ' + readSpeed + ' (' + readLatency + ')' +
                        ' | 写入 ' + writeSpeed + ' (' + writeLatency + ')' +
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

                        const countPattern = /^(?:[0-9]+|[0-9]{1,3}(?:[ ,][0-9]{3})+)$/;
                        const volumePattern = /^[0-9]+(?:\.[0-9]+)?[ \t]*[kMGTPEZY]?B$/i;
                        const formatSmartValue = (values, pattern, unit = '', renderer = value => value + unit) => {
                            const value = (values[0] ?? '').trim();
                            return pattern.test(value) ? renderer(value.replace(/[ ,\t]/g, ''))
                                : colorizeSsdHealth('--' + unit, 'unknown');
                        };
                        const life = formatSmartValue(nvme.Useds, /^[0-9]{1,3}$/, metrics.ssdLife.unit, used => metrics.ssdLife.render(100 - Number(used)));
                        const readTotal = formatSmartValue(nvme.Reads, volumePattern);
                        const writeTotal = formatSmartValue(nvme.Writtens, volumePattern);
                        const temperature = formatSmartValue(nvme.Temperatures, /^[0-9]+$/, metrics.ssdTemp.unit, metrics.ssdTemp.render);
                        output += '寿命: ' + life + ' (已读 ' + readTotal + ', 已写 ' + writeTotal + ') | 温度: ' + temperature;

                        output += ' | 活跃: ' + formatIo(io.summary.load, metrics.ssdLoad);
                        output += '<br>';

                        output += renderNvmeIo();

                        output += '<br>通电: ' + formatSmartValue(nvme.Cycles, countPattern, '次') +
                            ' | 不安全断电: ' + formatSmartValue(nvme.Shutdowns, countPattern, '次') +
                            ' | 累计: ' + formatSmartValue(nvme.Hours, countPattern, '小时');

                        output += '<br>' + renderSsdHealth(health);
                    }
                    return output || renderSsdHealth(getSsdHealth({}));

                } else {
                    return '提示: 未安装 NVMe硬盘 或已直通 NVMe 控制器!';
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
                const {hddTemp} = PVEManagerStatus.metrics;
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
                        output += `温度: <strong>${hddTemp.render(jsonData.temperature.current)}</strong>`;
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
                            deviceOutput = `<strong>${devicemodel}</strong><br>容量: ${capacity} | 已通电: ${powerOnHours}小时 | 温度: <strong>${hddTemp.render(devicetemp[1])}</strong>`;
                            outputs.push(deviceOutput);
                        }
                        } else if (value.indexOf("Temperature") !== -1 || value.match(/Airflow_Temperature/)) {
                        let devicetemps = device[6]?.matchAll(/19[0,4][\s\S]*?\-\s*(\d+)/gm);
                        for (const devicetemp of devicetemps || []) {
                        deviceOutput = `<strong>${devicemodel}</strong><br>容量: ${capacity} | 已通电: ${powerOnHours}小时 | 温度: <strong>${hddTemp.render(devicetemp[1])}</strong>`;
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
                const {colorizeStatus, statusStyle} = PVEManagerStatus;
                if (state.error) {
                    return '<i class="fa fa-fw fa-lg fa-times-circle critical"></i>' + colorizeStatus('检查更新失败', 'critical') + versionText;
                }
                if (!state.latest) return '<i class="fa fa-fw fa-lg fa-refresh fa-spin"></i>检查更新中...' + versionText;

                const current = version.slice(1).split('.').map(Number);
                const latest = state.latest.slice(1).split('.').map(Number);
                for (let i = 0; i < 3; i++) {
                    if (current[i] < latest[i]) {
                        const url = 'https://github.com/MiKing233/PVE-Manager-Status/releases/tag/' + state.latest;
                        return '<i class="fa fa-fw fa-lg fa-exclamation-circle warning"></i><a href="' + url + '" target="_blank" rel="noopener noreferrer" style="' + statusStyle('warning') + '">新版更新可用</a>' + versionText;
                    }
                    if (current[i] > latest[i]) {
                        return '<i class="fa fa-fw fa-lg fa-question-circle faded"></i>' + colorizeStatus('开发预览版本', 'unknown') + versionText;
                    }
                }
                return '<i class="fa fa-fw fa-lg fa-check-circle good"></i>' + colorizeStatus('已是最新版本', 'good') + versionText;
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

# 全域主題配色及數值動畫渲染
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

    // 數值動畫樣式及 Keyframes 定義
    style.textContent += `
        .pms-number {
            font-weight: bold;
            font-variant-numeric: tabular-nums;
            white-space: nowrap;
        }
        .pms-number-track, .pms-fan-label {
            --pms-ease: cubic-bezier(.22,.75,.25,1);
        }
        .pms-number-track {
            display: inline-flex;
            align-items: baseline;
            vertical-align: baseline;
        }
        .pms-number-cell {
            display: inline-grid;
            grid-template-columns: minmax(0, 1fr);
            overflow: hidden;
            flex: none;
            width: var(--pms-width-to);
            line-height: inherit;
        }
        .pms-number-glyph {
            grid-area: 1 / 1;
            justify-self: center;
            white-space: nowrap;
        }
        .pms-number-unit { white-space: pre; }
        .pms-number-old {
            color: var(--pms-old-color);
            animation: pms-number-out var(--pms-duration) var(--pms-ease) var(--pms-delay) both;
            user-select: none;
            pointer-events: none;
        }
        .pms-number-new {
            color: var(--pms-new-color);
            animation: pms-number-in var(--pms-duration) var(--pms-ease) var(--pms-delay) both;
        }
        .pms-number-tone {
            animation: pms-number-tone var(--pms-duration) var(--pms-ease) var(--pms-delay) both;
        }
        .pms-number-width {
            animation: pms-number-width var(--pms-duration) var(--pms-ease) var(--pms-delay) both;
        }

        /* 同組讀數同步伸縮, 僅字形滾動和變色保留逐位延遲 */
        .pms-number-width.pms-number-sync {
            animation-delay: 0ms;
            animation-timing-function: ease-in-out;
        }

        .pms-number-old.pms-number-dot { animation-name: pms-number-fade-out; }
        .pms-number-new.pms-number-dot { animation-name: pms-number-fade-in; }
        @keyframes pms-number-out {
            from { transform: translateY(0); opacity: 1; }
            to { transform: translateY(var(--pms-out)); opacity: 0; visibility: hidden; }
        }
        @keyframes pms-number-in {
            from { transform: translateY(var(--pms-in)); opacity: 0; }
            to { transform: translateY(0); opacity: 1; }
        }
        @keyframes pms-number-tone {
            from { color: var(--pms-old-color); }
            to { color: var(--pms-new-color); }
        }
        @keyframes pms-number-width {
            from { width: var(--pms-width-from); }
            to { width: var(--pms-width-to); }
        }
        @keyframes pms-number-fade-out {
            from { opacity: 1; }
            to { opacity: 0; visibility: hidden; }
        }
        @keyframes pms-number-fade-in {
            from { opacity: 0; }
            to { opacity: 1; }
        }

        /* 按實際內容寬度同步伸縮, 不假設不同字型的單位及分隔符等寬 */
        .pms-fan-in, .pms-fan-out {
            display: inline-grid;
            grid-template-columns: minmax(0, 1fr);
            vertical-align: baseline;
            animation: pms-fan-width var(--pms-duration) ease-in-out both;
        }
        .pms-fan-out {
            animation-direction: reverse;
            pointer-events: none;
            user-select: none;
        }
        .pms-fan-in > span, .pms-fan-out > span {
            min-width: 0;
            overflow: clip;
            white-space: pre;
        }
        .pms-fan-in .pms-fan-label {
            animation: pms-number-fade-in var(--pms-duration) var(--pms-ease) var(--pms-delay) both;
        }
        .pms-fan-out .pms-fan-label {
            animation: pms-number-fade-out var(--pms-duration) var(--pms-ease) both;
        }
        @keyframes pms-fan-width {
            from { grid-template-columns: minmax(0, 0fr); }
            to { grid-template-columns: minmax(0, 1fr); }
        }
        @media (prefers-reduced-motion: reduce) {
            .pms-number-track *, .pms-fan-in, .pms-fan-label { animation: none !important; }
            .pms-fan-out { display: none !important; }
            .pms-number-old { visibility: hidden !important; }
        }
    `;
    document.head.appendChild(style);

    // 靜態文字及動畫共用主題色, 僅在輸出 HTML 時編碼原始文字
    const colors = new Set(['low', 'medium', 'high', 'unknown']);
    const colorVar = color => `var(--pve-manager-status-${colors.has(color) ? color : 'unknown'})`;
    const encode = text => Ext.String.htmlEncode(String(text));
    const colorStyle = color => `color:${colorVar(color)}; font-weight:bold;`;
    const colorize = (text, color) => `<span style="${colorStyle(color)}">${encode(text)}</span>`;

    // SMART 及版本檢查共用狀態配色, 電源模式依 Governor 名稱判斷
    const statusColors = {good: 'low', warning: 'medium', critical: 'high', unknown: 'unknown'};
    const statusStyle = state => colorStyle(statusColors[state]);
    const colorizeStatus = (text, state) => colorize(text, statusColors[state]);

    function colorizeCpuMode(mode) {
        if (!mode) return colorize('--', 'unknown');
        const color = mode === 'powersave' ? 'low' : mode === 'performance' ? 'high' : 'medium';
        return colorize(mode, color);
    }

    // 平均頻率及執行緒列表共用最近一筆採樣, 不依賴欄位的渲染順序
    let lastCpuSample;
    function cpuFrequencies(value) {
        const raw = typeof value === 'string' ? value : '';
        if (lastCpuSample?.raw === raw) return lastCpuSample;

        // 以 processor 區隔記錄, physical id 可位於 cpu MHz 之前或之後
        const records = [];
        const fields = /^(processor|physical id|cpu MHz)[ \t]*:[ \t]*([^\r\n]*)/gm;
        const parseId = text => /^\d+$/.test(text) && Number.isSafeInteger(Number(text)) ? Number(text) : null;
        let cpu;
        for (const [, name, input] of raw.matchAll(fields)) {
            const text = input.trim();
            if (name === 'processor') {
                cpu = {id: parseId(text), packageId: null};
                records.push(cpu);
            } else if (name === 'physical id') {
                if (cpu) cpu.packageId = parseId(text);
            } else {
                if (!cpu || cpu.mhz !== undefined) {
                    cpu = {id: null, packageId: null};
                    records.push(cpu);
                }
                const mhz = /^\d+(?:\.\d+)?$/.test(text) ? Number(text) : NaN;
                cpu.mhz = Number.isFinite(mhz) ? mhz : null;
            }
        }

        // 邏輯 CPU 編號缺失或重複時, 僅靜態顯示本輪執行緒讀數
        const identified = records.length > 0 && records.every(({id}) => id !== null) &&
            new Set(records.map(({id}) => id)).size === records.length;
        const frequencies = records.filter(cpu => cpu.mhz !== undefined);
        if (identified) frequencies.sort((a, b) => a.id - b.id);

        // 封裝資訊不完整時改算全機平均, 邏輯編號有歧義時暫停計算
        const grouped = identified && records.every(cpu => cpu.packageId !== null);
        const totals = new Map();
        for (const {packageId, mhz} of records) {
            const id = grouped ? packageId : null;
            if (!totals.has(id)) totals.set(id, {khz: 0, count: 0});
            if (!identified || !Number.isFinite(mhz)) continue;
            const total = totals.get(id);
            total.khz += Math.round(mhz * 1000);
            total.count++;
        }

        // 拓撲不完整時才合併各路上下限, 任一路缺值則該側維持未知
        if (!totals.size) totals.set(null, {khz: 0, count: 0});
        const bounds = /^CPU (\d+|-) (min|max) MHz: (\d+(?:\.\d+)?|--)\r?$/gm;
        for (const [, socket, side, value] of raw.matchAll(bounds)) {
            const total = totals.get(grouped ? parseId(socket) : null);
            if (!total || total[side] === null) continue;
            const mhz = Math.trunc(Number(value));
            const merge = side === 'min' ? Math.min : Math.max;
            total[side] = Number.isSafeInteger(mhz) && mhz > 0 ? merge(total[side] ?? mhz, mhz) : null;
        }

        // 以 kHz 加總再四捨五入至整數 MHz, 整個封裝缺少有效讀數時保留 --
        const averages = Array.from(totals, ([id, {khz, count, min, max}]) => ({
            id, min, max, mhz: count ? Math.round(khz / (count * 1000)) : null
        })).sort((a, b) => a.id - b.id);
        lastCpuSample = {raw, frequencies, identified, averages};
        return lastCpuSample;
    }

    // 從當前節點的狀態資料判斷路數, 拓撲未知時才以感測器數量推斷
    function hasMultipleCpus(field, sensorCount, sample) {
        const panel = field.ownerCt;
        const sockets = Number(panel?.getRecordValue?.('cpuinfo')?.sockets);
        if (sockets > 1) return true;
        const data = sample ?? cpuFrequencies(panel?.getRecordValue?.('cpufreq'));
        if (data.averages.length > 1) return true;
        if (sockets === 1 || data.averages.some(cpu => cpu.id !== null)) return false;
        return sensorCount > 1;
    }

    // 每路獨立一行, 只對平均頻率播放單值動畫
    function renderCpuFrequencies(field, value) {
        const sample = cpuFrequencies(value);
        const multiCpu = hasMultipleCpus(field, 0, sample);
        const context = numericContext(field, multiCpu ? 'packages' : 'average');
        const format = mhz => mhz ? `${mhz} MHz` : metrics.cpuFreq.render(null);
        return sample.averages.map(({id, mhz, min, max}) => {
            const label = multiCpu && id !== null ? `CPU ${id} 平均` : 'CPU平均';
            const key = id === null ? 'node' : `package:${id}`;
            const average = renderNumericValue(field, key, metrics.cpuFreq.sample(mhz), context);
            return `${label}: ${average} | 最小: ${format(min)} | 最大: ${format(max)}`;
        }).join('<br>');
    }

    // 靜態及動畫共用採樣值與配色, 靜態輸出不讀寫動畫狀態
    function metric(unit, classify) {
        function sample(text) {
            const value = typeof text === 'string' && text.trim() ? Number(text) : text;
            return Number.isFinite(value)
                ? {value, text, unit, color: classify(value)}
                : {value: null, text: '--', unit, color: 'unknown'};
        }

        function render(text) {
            const reading = sample(text);
            return colorize(reading.text + unit, reading.color);
        }

        const animate = (field, key, text) => renderNumericValue(field, key, sample(text));
        return {unit, sample, render, animate};
    }

    // 一般指標達到上限即為高值, I/O 速度及延遲須嚴格超過上限
    const thresholds = (medium, high) => value => value < medium ? 'low' : value < high ? 'medium' : 'high';
    const ioThresholds = (medium, high) => value => value < medium ? 'low' : value > high ? 'high' : 'medium';
    const metrics = {
        cpuPower: metric(' W', thresholds(20, 50)),
        cpuFreq: metric(' MHz', thresholds(1500, 3000)),
        cpuTemp: metric('°C', thresholds(60, 80)),
        gpuTemp: metric('°C', thresholds(60, 80)),
        acpiTemp: metric('°C', thresholds(60, 80)),
        pchTemp: metric('°C', thresholds(70, 85)),
        fanRpm: metric('转/分钟', thresholds(1500, 3000)),
        ssdLife: metric('%', value => value < 50 ? 'high' : value < 80 ? 'medium' : 'low'),
        ssdTemp: metric('°C', thresholds(50, 70)),
        ssdLoad: metric('%', thresholds(50, 80)),
        nsUsage: metric('%', thresholds(80, 90)),
        ioSpeed: metric('MiB/s', ioThresholds(100, 1000)),
        ioLatency: metric('ms', ioThresholds(1, 5)),
        hddTemp: metric('°C', thresholds(40, 50))
    };

    // Namespace 容量及活躍度依顯示精度上色, 進度條寬度保留原始比例
    function renderPercentBar(pct, metric) {
        const valid = Number.isFinite(pct);
        const reading = metric.sample(valid ? pct.toFixed(2) : null);
        const color = colorVar(reading.color);
        const style = valid
            ? `width:${pct}%; background:${color};`
            : `width:100%; opacity:0.5; background:repeating-linear-gradient(135deg, transparent 0px, transparent 4px, ${color} 4px, ${color} 6px);`;
        return {
            label: colorize(valid ? reading.text + reading.unit : '无法获取', reading.color),
            bar: `<div style="height:9px; margin:3px 0; background:rgba(128,128,128,0.2); border-radius:3px; overflow:hidden;"><div style="height:100%; ${style}"></div></div>`
        };
    }

    // 數值動畫狀態限定於 Widget, 節點及指標, Widget 銷毀後可由 GC 回收
    const numericStates = new WeakMap();
    const duration = 340;
    const stagger = 42;
    const numericText = /^-?\d+(?:\.\d+)?$/;
    const glyphWidth = glyph => !glyph ? 0 : glyph === '.' ? 0.5 : glyph === '-' ? 0.6 : 1;

    // 同一組讀數共用節點, 可見性及採樣時間, 避免逐核心查詢 Widget
    function numericContext(field, group) {
        const panel = field?.up?.('pveNodeStatus');
        const node = panel?.pveSelNode?.data?.node;
        if (!panel || !node || field.destroyed || field.destroying ||
            document.hidden || (field.isVisible && !field.isVisible(true))) {
            numericStates.delete(field);
            return null;
        }
        let state = numericStates.get(field);

        // 切換顯示範圍時重建基準, 每次只保留本輪仍在顯示的封裝或感測器
        if (!state || state.panel !== panel || state.node !== node || state.group !== group) {
            state = {panel, node, group, metrics: new Map()};
            numericStates.set(field, state);
        }
        const previous = state.metrics;
        if (group) state.metrics = new Map();
        const reduced = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
        return {previous, metrics: state.metrics, now: performance.now(), reduced, syncWidth: group === 'batch'};
    }

    // 同一批讀數共用採樣狀態, 風扇列表另保留一輪排列供進出動畫配對
    function numericBatch(field) {
        const batch = numericContext(field, 'batch');
        const render = (metric, key, text) => batch
            ? renderNumericValue(field, key, metric.sample(text), batch)
            : metric.render(text);
        render.fans = (fans, counts) => renderFans(fans, counts, batch);
        return render;
    }

    // 單值與列表共用動畫時效檢查, 避免重播未完成或過期的讀數
    function canAnimate(frame, previous) {
        return previous && !frame.reduced && frame.now >= previous.end && frame.now - previous.at <= 10000;
    }

    // 螢幕閱讀器只讀取目前值, 忽略軌道內的新舊字形
    function numberTrack(label, body, style) {
        return `<span class="pms-number" style="${style}" role="img" aria-label="${encode(label)}"><span class="pms-number-track" aria-hidden="true">${body}</span></span>`;
    }

    // 風扇進出時整段同步伸縮, 數字與單位依方向逐個滾入或滾出
    function fanSegment(enter, prefix, sample, suffix = '') {
        const label = value => value ? `<span class="pms-fan-label">${encode(value)}</span>` : '';
        let body = '';
        if (sample) {
            const {color, unit, text} = sample;
            const motion = enter ? 'pms-number-new' : 'pms-number-old';
            const cells = [...text, unit].map((token, i) => {
                const delay = (enter ? i : text.length - i) * stagger;
                const width = token === unit ? 'max-content' : '1ch';
                return `<span class="pms-number-cell" style="--pms-width-to:${width};--pms-delay:${delay}ms"><span class="pms-number-glyph ${motion}">${encode(token)}</span></span>`;
            });
            const style = `--pms-old-color:${colorVar(color)};--pms-new-color:${colorVar(color)};--pms-in:100%;--pms-out:100%`;
            body = numberTrack(text + unit, cells.join(''), style);
        }
        const style = `--pms-duration:${duration}ms;--pms-delay:${3 * stagger}ms`;
        const attrs = enter ? 'class="pms-fan-in"' : 'class="pms-fan-out" aria-hidden="true"';
        return `<span ${attrs} style="${style}"><span>${label(prefix)}${body}${label(suffix)}</span></span>`;
    }

    // 依原有分類排列有效轉速, 沒有讀數時只顯示一個整組無效值
    function renderFans(fans, counts, batch) {
        const items = [];
        function append(group, label) {
            group.forEach(({key, text}, i) => {
                items.push({key, text, prefix: i ? '' : label, unique: counts.get(key) === 1});
            });
        }
        append(fans.cpu, 'CPU-');
        append(fans.motherboard, '主板-');
        append(fans.pump, '水冷-');
        append(fans.system, fans.cpu.length || fans.pump.length ? '系统-' : '');
        if (!items.length) items.push({key: 'no-rpm', text: null, prefix: '', unique: true});

        const rpm = metrics.fanRpm;
        if (!batch) return items.map(item => item.prefix + rpm.render(item.text)).join(', ');
        const last = batch.previous.get('fans');
        const row = {items, at: batch.now, end: batch.now};
        batch.metrics.set('fans', row);
        const active = canAnimate(batch, last);
        const before = active ? last.items : [];

        // 無效值只和第一個可見位置過渡, 其他讀數依晶片與標籤配對
        const old = new Map(before.map(item => [item.key, item]));
        const incoming = items.map((item, i) => {
            const previous = i === 0 && (item.text === null || before[0]?.text === null)
                ? before[0] : old.get(item.key);
            return {previous, item};
        });

        // 以保留的通道對齊兩輪順序, 避免同時增減風扇時退場項目跳位
        const positions = new Map(incoming.map(({previous}, i) => [previous, i]));
        const pairs = [];
        let cursor = 0;
        for (const previous of before) {
            const index = positions.get(previous);
            if (index !== undefined) {
                while (cursor <= index) pairs.push(incoming[cursor++]);
            } else if (previous.unique && (counts.get(previous.key) || 0) <= 1) {
                pairs.push({previous});
            }
        }
        pairs.push(...incoming.slice(cursor));

        // 第一個保留項目前的逗號隨左側讀數進出, 其餘逗號隨右側讀數進出
        const anchor = pairs.findIndex(pair => pair.previous && pair.item);
        return pairs.map(({previous, item}, i) => {
            const fan = item || previous;
            const first = item ? items[0] : before[0];
            const leading = anchor < 0 ? fan !== first : i > anchor;
            const prefix = leading ? ', ' : '';
            const suffix = i < anchor ? ', ' : '';

            // 進場讀數作為下一輪基準, 退場讀數只參與本輪動畫
            if (!item || (active && !previous && item.unique)) {
                const sample = rpm.sample(fan.text);
                const end = batch.now + duration + fan.text.length * stagger;
                row.end = Math.max(row.end, end);
                if (item) batch.metrics.set(item.key, {...sample, at: batch.now, end});
                return fanSegment(!!item, prefix + fan.prefix, sample, suffix);
            }

            // 分類名稱可能隨其他風扇進出而改變, 保留原通道的轉速歷史
            let label = item.prefix;
            if (previous && previous.prefix !== item.prefix) {
                label = (previous.prefix ? fanSegment(false, previous.prefix) : '') +
                    (item.prefix ? fanSegment(true, item.prefix) : '');
            }
            const value = item.unique
                ? renderNumericValue(null, item.key, rpm.sample(item.text), batch, previous?.key ?? null)
                : rpm.render(item.text);
            row.end = Math.max(row.end, batch.metrics.get(item.key)?.end ?? batch.now);
            return prefix + label + value + suffix;
        }).join('');
    }

    function alignNumericGlyphs(oldText, newText) {
        // 無效值的短橫線採用左對齊; 有效數值以位權對齊
        if (!numericText.test(oldText) || !numericText.test(newText)) {
            return Array.from({length: Math.max(oldText.length, newText.length)}, (_, i) =>
                [oldText[i] || '', newText[i] || '']);
        }
        const split = text => {
            const negative = text.startsWith('-');
            const [integer, fraction = ''] = (negative ? text.slice(1) : text).split('.');
            return {sign: negative ? '-' : '', integer, fraction};
        };
        const a = split(oldText), b = split(newText);
        const width = Math.max(a.integer.length, b.integer.length);
        const left = a.integer.padStart(width, ' '), right = b.integer.padStart(width, ' ');
        const pairs = Array.from({length: width}, (_, i) => [left[i].trim(), right[i].trim()]);
        if (a.sign || b.sign) pairs.unshift([a.sign, b.sign]);
        if (a.fraction || b.fraction) {
            pairs.push([a.fraction ? '.' : '', b.fraction ? '.' : '']);
            for (let i = 0; i < Math.max(a.fraction.length, b.fraction.length); i++) {
                pairs.push([a.fraction[i] || '', b.fraction[i] || '']);
            }
        }
        return pairs;
    }

    // 共用數值渲染函式, 支援靜態渲染及逐位過渡動畫
    // previousKey 可指定過渡起點, 新讀數始終存入當前 key
    function renderNumericValue(field, key, {value, text, unit = '', color, animate = true}, frame, previousKey = key) {
        const current = {
            value: Number.isFinite(value) ? value : null,
            text: String(text ?? '--'), unit: String(unit),
            color: colors.has(color) ? color : 'unknown'
        };
        const supported = text => text.length <= 24 && (numericText.test(text) || text === '--');
        const plain = () => `<span class="pms-number" style="color:${colorVar(current.color)}">${encode(current.text + current.unit)}</span>`;
        // 靜態渲染不得覆蓋同一 Widget 的動畫狀態 (供後續 Tooltip 復用)
        if (!supported(current.text)) {
            if (animate && field && typeof field === 'object') numericStates.get(field)?.metrics.delete(key);
            return plain();
        }
        const glyph = (text, classes = '') => `<span class="pms-number-glyph${classes ? ' ' + classes : ''}">${encode(text)}</span>`;
        const cell = (before, after, delay, body, animated = false) => {
            const w0 = glyphWidth(before), w1 = glyphWidth(after);
            const sizing = `--pms-width-from:${w0}ch;--pms-width-to:${w1}ch;--pms-delay:${delay}ms`;
            const widthClass = frame?.syncWidth ? ' pms-number-width pms-number-sync' : ' pms-number-width';
            return `<span class="pms-number-cell${animated && w0 !== w1 ? widthClass : ''}" style="${sizing}">${body}</span>`;
        };
        const wrap = (body, vars) => numberTrack(current.text + current.unit, body, vars);
        const steady = () => wrap([...current.text].map(c => cell(c, c, 0, glyph(c))).join('') +
            `<span class="pms-number-unit">${encode(current.unit)}</span>`, `color:${colorVar(current.color)}`);

        if (!animate) return steady();

        // 背景頁面, 未知初始狀態, 快速重入與長時間離開後, 直接顯示新值
        const context = frame === undefined ? numericContext(field) : frame;
        if (!context) return steady();
        const {now, metrics} = context;
        const previous = context.previous.get(previousKey);
        current.at = now;
        current.end = now;
        metrics.set(key, current);

        // 批次渲染時僅為需要過渡的讀數建立逐位元素
        if (!canAnimate(context, previous) ||
            previous.unit !== current.unit || !supported(previous.text) ||
            (previous.text === current.text && previous.color === current.color)) return context.syncWidth ? plain() : steady();

        // 方向由數值決定, 不比較個別數位; 無效值恢復固定向上, 失效固定向下
        const up = previous.value === null ? true : current.value === null ? false : current.value >= previous.value;
        const tint = previous.color !== current.color;
        const pairs = alignNumericGlyphs(previous.text, current.text);
        const tokens = pairs.map(([before, after]) => ({before, after, changed: before !== after}));
        if (current.unit) tokens.push({before: current.unit, after: current.unit, unit: true});
        const active = tokens.filter(token => token.changed || tint);
        if (!up) active.reverse();
        active.forEach((token, i) => { token.delay = i * stagger; });
        current.end = now + duration + Math.max(0, active.length - 1) * stagger;
        const body = tokens.map(({before, after, changed, unit, delay = 0}) => {
            const tone = tint ? ' pms-number-tone' : '';
            if (unit) return `<span class="pms-number-unit${tone}" style="--pms-delay:${delay}ms">${encode(after)}</span>`;
            if (!changed) return cell(before, after, delay, glyph(after, tint ? 'pms-number-tone' : ''));
            const old = before ? glyph(before, 'pms-number-old' + (before === '.' ? ' pms-number-dot' : '')) : '';
            const next = after ? glyph(after, 'pms-number-new' + (after === '.' ? ' pms-number-dot' : '')) : '';
            return cell(before, after, delay, old + next, true);
        }).join('');
        const vars = `color:${colorVar(current.color)};--pms-old-color:${colorVar(previous.color)};--pms-new-color:${colorVar(current.color)};--pms-duration:${duration}ms;--pms-in:${up ? 100 : -100}%;--pms-out:${up ? -100 : 100}%`;
        return wrap(body, vars);
    }

    window.PVEManagerStatus = {
        metrics, cpuFrequencies, hasMultipleCpus, renderCpuFrequencies, colorizeCpuMode, colorizeStatus, statusStyle,
        renderPercentBar, renderNumericValue, numericBatch
    };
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

    # itemId:cpufreq(CPU频率): 每个物理 CPU 占1行, 至少保留1行
    # 同时统计 corefreq 使用的逻辑 CPU 数量, 避免重复读取 /proc/cpuinfo
    local thread_count package_count
    read -r thread_count package_count < <(awk -F: '
        /^processor[[:blank:]]*:/ { threads++ }
        /^physical id[[:blank:]]*:/ && $2 ~ /^[[:blank:]]*[0-9]+[[:blank:]]*$/ { packages[$2 + 0] = 1; mapped++ }
        END { print threads + 0, (mapped == threads ? length(packages) : 0) }
    ' /proc/cpuinfo)
    total_lines=$((total_lines + (package_count > 0 ? package_count : 1)))
    module_count=$((module_count + 1))

    # itemId:sensors(传感器): 主信息固定1行
    total_lines=$((total_lines + 1))
    module_count=$((module_count + 1))
    # 按 CPU 传感器区块分别计算核心温度行数
    local sensor_core_lines=$(sudo sensors 2>/dev/null | awk '
        BEGIN { RS = "\n([ \t\r]*\n)+"; FS = "\n" }
        { gsub(/Â|\r/, ""); sub(/^[ \t]*\n/, "") }
        $1 ~ /^(coretemp-isa|k10temp-pci)-[0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F]$/ {
            cores = 0
            for (i = 2; i <= NF; i++)
                if ($i ~ /^Core [0-9]+:[ \t]*[+-]?[0-9]+(\.[0-9]+)?[ \t]*°C/) cores++
            if (cores > 1) lines += int((cores + 3) / 4)
        }
        END { print lines + 0 }
    ')
    total_lines=$((total_lines + sensor_core_lines))

    # itemId:corefreq(核心频率): 无固定行
    module_count=$((module_count + 1))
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
