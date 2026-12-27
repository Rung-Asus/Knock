#!/bin/sh
#
#Knock.sh: Router Commands for non-admin users
#
#To install:
#        1) Move script to /jffs/scripts/ directory
#        2) Run 'sh /jffs/scripts/knock.sh -install'
#	 3) Follow install prompts to edit config and start knock background process
#        3A) -or- Manually update knock.cfg configuration file in the /jffs/addons/knock.d/ folder
#                Format of file is:
#                Port Number <space> Interface(s) [comma separated] <space> Command to execute [to end of line]
#                Default configuration file has use-case examples:
#                        Wake PC, reboot router, and run custom enable/disable scripts (e.g. for VPN Director rules)
#        4A) Run 'knock -start'
#
#Users can now execute commands by sending port knocks
#        (e.g. for main lan interface command, enter browser url: http://192.168.50.1:44444)
#
#To update configuration:
#        Run 'knock -stop'
#        Run 'knock -edit'
#         -or- Manually update /jffs/addons/knock.d/knock.cfg
#        Run 'knock -start'
#
#To display current installation and run status:
#        Run 'knock -status'
#
#To display current configuration file information:
#        Run 'knock -config'
#
#To update to the lastest version of script:
#        Run 'knock -update'
#
#To uninstall:
#        Run 'knock -uninstall'
#
#Main menu:
#	Run 'knock'
#
#Many thanks to @Viktor Jaep for all his help, input and testing of this script!
#Some concepts in this script were derved from @Viktor Jaep's awesome Tailmon script
#Original concept credit to @RMerlin (https://www.snbforums.com/threads/wake-on-lan-per-http-https-script.7958/post-47811)
#
#Developed by Rung and Martinski
#
#-----------------------------------------------------------------------
# Last Updated: 2026-Dec-27
########################################################################

#Update Log:
# 1.3
# - Fix for updated screen command
# 1.4
# - Added git branch switching for update command (knock -develop or knock -main)
# 2.0
# - Added profile.add alias for knock
# - Added -status command (shows version, installed status, and run status)
# - Added optional install of screen utility as part of installation process
# - Added -edit command to edit the config file with a miniture embedded line editor
# - Updated installation with guided actions including editing config & starting background process
# - Improved visuals, progress feedback, & error checking
# - Added an SSH UI with install, configure, and uninstall functions (and more). "e" = Exit
# - Moved "REV" to "version" variable to be compatible with amtm
# - Added amtmupdate command
# 2.0.1
# - Fix for iphone packets having constant 0 ID
# 2.0.2
# - Fix for double knock early exit bug
# - Fix for packets without DF flag set
# 2.1.0
# - Prepare for Martinski merge
# - readonly constants, string definition quotes, function definition style, rearanged & renamed subroutines & variables
# - Added min knock port, changed fake ID
# - Merged Martinski interactive test, logger, mutex lock
# - Added force kill during restart (mutext lock), added knock log level
# - Merged Martinski ShowConfig, firewall code
# - Added new firewall check to ShowStatus for missing firewall rules
# 3.0.0
# - Major overhaul by Martinski including
#   - Daemon mode eliminating need for screen and entware
#   - Config file to revert to screen mode, future config options
#   - UDP knock option
#   - Usability, performance, and stability improvements throughout
# - Updated URL display for new UDP/TCP tags
# - Removed code for 2.x compatibility during beta
# 3.1.0
# - Added clipboard paste capability to editor
# - Fixed wrong version displayed after update
# - Ugraded editor to navigatable fields
# - Screen phase out: Remove option to install screen
# - Provided method to direct install develop version
# - Fixed issue with Skynet flooding the dmesg buffer with unsolicited WAN traffic entries.
# - Correctly display new version during update
# 3.2.0
# - New "Email Notifications" feature.
# - Removed support for Entware 'screen' utility.
# 3.3.0
# - Adding cryptographic signature verificaiton to knock.sh updates
# 3.3.1
# - Fixed missing file error
# 3.3.2
# - Add option to delete script when declining install
# 3.3.3
# - Changed signature format to RSA-PSS padding
# 3.3.4
# - Changed signing algorithm to use EC P-256 keys
# 3.3.5
# - Removed RSA signatures, added sig verifcation with supplied pub key
# - Increased reboot wait to 60 seconds
# 3.3.6
# - Added P-384 key to prepare for key rotation
# - Improved signature checking capability of external files
# 3.3.7
# - Added post quantum SLH-DSA-SHA2-128s signature w/ fallback to EC
#    P-384 for routers with openssl 1.1.1
# - Indicated how key enforcement happens in 3.3.8
# - Added 2nd check for fake code
# - Improved legacy openssl check
# - Remove key enforcement if public key is supplied
# - Simplify legacy key processing, add cli leg key check
# 3.3.8
# - Rolled beta code into stable
# - Signed SLH key
#-----------------------------------------------------------------------#
set -u

readonly version=3.3.8
readonly REV="$version"
readonly VERS_TAG="Stable_26122716"
readonly INTERVAL=5
readonly MIN_KNOCK_PORT=1024  #Avoid well-known RESERVED ports#
readonly MULTI_PORT_KNOCK_WAIT=30
# MAXIMUM number for a multi-port knock sequence #
readonly MULTI_PORT_KNOCK_MAX=6

# Give priority to built-in binaries #
export PATH="/bin:/usr/bin:/sbin:/usr/sbin:$PATH"

#-------------------------------------#
# Added by Martinski W. [2026-May-17] #
#-------------------------------------#
readonly scriptFilePath="$0"
readonly scriptFileName="${0##*/}"
readonly scriptFNameTag="${scriptFileName%%.*}"
readonly logTagStr="${scriptFNameTag}_[$$]"

readonly pLogALERT=1
readonly pLogCRITC=2
readonly pLogERROR=3
readonly pLogWARNG=4
readonly pLogNOTIC=5
readonly pLogINFOR=6

readonly CLEARct="\e[0m"
readonly REDct="\e[1;31m"
readonly GREENct="\e[1;32m"
readonly YELLWct="\e[1;33m"
readonly MAGNTct="\e[1;35m"
readonly CRITLct="\e[1;41m"
readonly ERRORct="$REDct"
readonly WARNGct="$YELLWct"
readonly GRAYEDct="\e[0;30;47m"
readonly BOLDUNDERLN="\e[1;4m"

readonly TEMP_DIR="/tmp/var/tmp"
readonly shScriptName="knock.sh"
readonly pKnockConfig="knock.cfg"
readonly scriptConfig="config.txt"
readonly knockWaitTimerName="knockWaitTimer"
readonly knockLoopDaemonSEM="${TEMP_DIR}/knockLoopDaemon.FSEM"

if [ -t 0 ] && ! tty | grep -qwi 'NOT'
then
	readonly isInteractive=true
	readonly stty_save="$(stty -g)"   #Save settings (e.g. blocking input)#
else
	readonly isInteractive=false
fi

if [ "$isInteractive" = "false" ] && { [ $# -eq 0 ] || [ -z "$1" ] ; }
then
	logger -st "$logTagStr" -p 3 "**ERROR**: CLI Menu is NOT available in a non-interactive shell"
	exit 1
fi

#----------------------------------------#
# Modified by Martinski W. [2026-Jun-06] #
#----------------------------------------#
readonly ADDONS_DIR="/jffs/addons"
readonly SCRIPTS_DIR="/jffs/scripts"
readonly INSTALL_DIR="${ADDONS_DIR}/knock.d"
readonly scriptFLink="$(readlink -f "$0")"
readonly optConfFile="${INSTALL_DIR}/$scriptConfig"
readonly configFPath="${INSTALL_DIR}/$pKnockConfig"
readonly savedConfig="${TEMP_DIR}/$pKnockConfig"
readonly iptFW1="${TEMP_DIR}/${scriptFNameTag}_iptables1.txt"
readonly iptFW2="${TEMP_DIR}/${scriptFNameTag}_iptables2.txt"
readonly versionFName="version.txt"
readonly versionFPath="${INSTALL_DIR}/$versionFName"
readonly shScriptFile="${SCRIPTS_DIR}/$shScriptName"
readonly profileAdd="/jffs/configs/profile.add"
readonly usbPostMount="${SCRIPTS_DIR}/post-mount"
readonly firewallStart="${SCRIPTS_DIR}/firewall-start"
readonly servicesStart="${SCRIPTS_DIR}/services-start"
readonly developFlag="${INSTALL_DIR}/develop"
readonly cm="\xE2\x9C\x94"

#Added for signature verification
readonly shScriptFileUnverified="${TEMP_DIR}/$shScriptName"
readonly publickey1="${TEMP_DIR}/pubknock1.pem"
readonly publickey2="${TEMP_DIR}/pubknock2.pem"
readonly signblock="-----BEGIN SIGNATURE-----"
readonly signblockleg="-----BEGIN LEGACY SIGNATURE-----"
readonly pqsigsize=7856
sigtype=""

# For Debug Logging of Port Knocks #
logKnockEnabled=false
readonly logKnockFName="portKnock_DEBUG.LOG"
readonly logKnockFPath="${INSTALL_DIR}/$logKnockFName"
readonly logKnockSizeMAX=32768  #32KB or 64KB=65536#
readonly logKnockTimeStamp="%Y-%b-%d %H:%M:%S"

#Variables for built-in field editor#
readonly uprow1="\e[1A"
readonly uprow2="\e[2A"
readonly uprow3="\e[3A"
readonly uprow4="\e[4A"
readonly dnrow1="\e[1B"
readonly dnrow2="\e[2B"
readonly dnrow3="\e[3B"
readonly dnrow4="\e[4B"
readonly wrapoff="\e[?7l"
readonly wrapon="\e[?7h"
readonly clearline="\e[K"  #Clear line at cursor#
readonly linehelp1g="${wrapoff}| ${GREENct}Enter a comment for this port knocking entry.${CLEARct}${wrapon}"
readonly linehelp2g="${wrapoff}| ${GREENct}Enter the knock port(s) [comma separated]. Use xxxx:U syntax for UDP ports.${CLEARct}${wrapon}"
readonly linehelp3g="${wrapoff}| ${GREENct}Enter the incoming knock interface(s) [comma separated].${CLEARct}${wrapon}"
readonly linehelp4g="${wrapoff}| ${GREENct}Enter the command to be executed when this knock is received.${CLEARct}${wrapon}"

#To handle ID field from iOS always being ZERO#
readonly FAKE_NUMID=65555   #Valid ID values are below 64K#
readonly FAKE_KMESG="$shScriptName IN= OUT= MAC= SRC= DST= LEN= TOS= PREC= TTL= ID=$FAKE_NUMID PROTO="

#-------------------------------------#
# Added by Martinski W. [2026-Aug-06] #
#-------------------------------------#
readonly dmesgKnockLinesMAX=100
readonly dmesgKnockLogFILE="${TEMP_DIR}/knock_dmesg.LOG"

if [ ! -f "$developFlag" ]
then
	readonly branchxStr_TAG=""
	readonly developVer_TAG=""
	readonly versionStr_TAG="$version"
else
	readonly branchxStr_TAG="[Branch: development]"
	readonly developVer_TAG="[${version}_${VERS_TAG}]"
	readonly versionStr_TAG="${version}_$VERS_TAG"
fi

# The shared AMTM Email Configuration file with user-defined settings #
readonly AMTM_Mail_Dir_Path="${ADDONS_DIR}/amtm/mail"
readonly AMTM_Mail_Conf_File="${AMTM_Mail_Dir_Path}/email.conf"
readonly AMTM_Mail_Pswd_File="${AMTM_Mail_Dir_Path}/emailpw.enc"

# The custom SendEmail Script to handle email notifications #
readonly SEND_EMAIL_BRANCH="master"
readonly SEND_EMAIL_URL_BASE2="https://raw.githubusercontent.com/MartinSkyW"
readonly SEND_EMAIL_URL_BASE1="https://raw.githubusercontent.com/Martinski4GitHub"
readonly SEND_EMAIL_REPO_URL1="${SEND_EMAIL_URL_BASE1}/SendEmail/$SEND_EMAIL_BRANCH"
readonly SEND_EMAIL_REPO_URL2="${SEND_EMAIL_URL_BASE2}/SendEmail/$SEND_EMAIL_BRANCH"

readonly SEND_EMAIL_SCRIPT_TNAME="SendEmail"
readonly SEND_EMAIL_SCRIPT_FNAME="${SEND_EMAIL_SCRIPT_TNAME}.sh"
readonly SEND_EMAIL_INSTALL_PATH="${ADDONS_DIR}/${SEND_EMAIL_SCRIPT_TNAME}.d"
readonly SEND_EMAIL_SCRIPT_FPATH="${SEND_EMAIL_INSTALL_PATH}/$SEND_EMAIL_SCRIPT_FNAME"
readonly SEND_EMAIL_SYMBLK_FPATH="${SCRIPTS_DIR}/$SEND_EMAIL_SCRIPT_TNAME"

readonly SCRIPT_REPO_URL="https://raw.githubusercontent.com/Rung-Asus/Knock"
readonly SCRIPT_URL_MAIN="${SCRIPT_REPO_URL}/main"
readonly SCRIPT_URL_DEVL="${SCRIPT_REPO_URL}/develop"
gitURL_REPO="$SCRIPT_URL_MAIN"

readonly curlHTTPstatusStr="HTTP_Status_Code"
readonly curlTmpLogFile="${TEMP_DIR}/tmpCurl_${scriptFNameTag}_$$.TMP.LOG"
readonly curlErrLogFile="${TEMP_DIR}/tmpCurl_${scriptFNameTag}_$$.ERR.LOG"

# Workaround for Entware ELF binaries compiled with RUNPATH #
unset LD_LIBRARY_PATH
[ "$HOME" != "/root" ] && export HOME="/root"

readonly emailSenderID="Knock"
readonly tmpEmailBodyFPath="${TEMP_DIR}/tmpEMailBody_${scriptFNameTag}_$$.TMP"

# User-configurable email settings #
email_CC_Name=""
email_CC_Addr=""
email_CC_Addr_OK=false
email_FormatType="HTML"
email_ENABLEDopt=false
isEmailFormatTypeHTML=true
isEmailConfigEnabledInAMTM=false

#----------------------------------------#
# Modified by Martinski W. [2026-May-17] #
#----------------------------------------#
#Trap exit to restore TTY#
trap 'CleanUp' HUP INT QUIT ABRT TERM

#----------------------------------------#
# Modified by Martinski W. [2026-Jun-18] #
#----------------------------------------#
banner()
{
	local spaceLen=45
	clear
	echo
	printf " _                      _           _     \n"
	printf "| | __ _ __   ___   ___| | __   ___| |__  \n"
	printf "| |/ /| '_ \ / _ \ / __| |/ /  / __| '_ \ \n"
	printf "|   < | | | | (_) | (__|   <  _\__ \ | | |\n"
	printf "|_|\_\|_| |_|\___/ \___|_|\_\(_)___/_| |_| ${GREENct}v${REV}${CLEARct}\n"

	if [ -n "$branchxStr_TAG" ]
	then
        printf "\n${MAGNTct}%s${CLEARct}\n" "$(_CenterTextStr_ "$branchxStr_TAG" "$spaceLen")"
	fi
	if [ -n "$developVer_TAG" ]
	then
		printf "${MAGNTct}%s${CLEARct}\n" "$(_CenterTextStr_ "$developVer_TAG" "$spaceLen")"
	fi
	echo
}

#----------------------------------------#
# Modified by Martinski W. [2026-May-17] #
#----------------------------------------#
#Trap exit to restore tty to normal#
CleanUp()
{
	if [ -n "${stty_save:+xSETOKx}" ]
	then stty "$stty_save"
	fi
	banner
	printf "\nExiting...\n"
	_ReleaseMutexFLock_ checkLockOK
	exit 1
}

###############################################
# Rung's tiny line editor
#
EditLine()
{
#
#Input:
#	$header = Text in front of edit line
#	$st = current data in edit string
#Output:
#	$st = user edited version of string
#	$keypress2 = exit key ("<ENT>" = enter,
#                     "<UP>" = up, "<DN>" = down)
#
#Note: $st should only a single line of ascii
# characters w/o control charaters (tabs will
# be converted to spaces)

left="\x08"              #Cursor left 1#
right="\e[C"             #Cursor right 1#
savecursor="\e7"         #Save current cursor position [ANSI standard]#
restorecursor="\e8"      #Restore current cursor position [ANSI standard]#
startline="\x0d"         #Move to start of line#
rightcursor1="\e["       #Cursor right x (start)#
rightcursor2="C"         #Cursor right x (end)#
moreright="\e[7m>\e[0m"  #Inverse ">"#
moreleft="\e[7m<\e[0m"   #Inverse "<"#

#----------------------------------------#
# Modified by Martinski W. [2026-Jul-28] #
#----------------------------------------#
GetKeyPress2()
{
#Assumes inptut blocking has been disabled ('stty -echo -icanon -icrnl time 0 min 0')
#Scans keyboard and returns immediately if nothing is pressed
#
#Output:
#	return code = number of characters returned (0 = no key press)
#	$keypress = raw undecoded key data
#	$keypress2 = character entered or ascii representation of entered control code (size > 1)

	keypress="$(cat)"
	if [ "${#keypress}" -eq 0 ]
	then return 0
	fi

	num="$(printf "%d" "'$keypress")"

	case $num in
	 9) keypress2="<TAB>";;
	 13) keypress2="<ENT>";;
	 27) case ${keypress:1} in
		 [A) keypress2="<UP>";;
		 [B) keypress2="<DN>";;
		 [C) keypress2="<RT>";;
		 [D) keypress2="<LF>";;
		 [F|[4~) keypress2="<END>";;
		 [H|[1~) keypress2="<HME>";;
		 [2~) keypress2="<INS>";;
		 [3~) keypress2="<DEL>";;
		 [5~) keypress2="<PGU>";;
		 [6~) keypress2="<PGD>";;
		 *) keypress2="^[${keypress:1}";;
		esac;;
	 [1-7] | 1[0-9] | 2[0-6]) keypress2='^'$(printf "\x$(printf %x $((64 + num)))");;
	 29) keypress2="^]${keypress:1}";;
	 30) keypress2="^^${keypress:1}";;
	 31) keypress2="^_${keypress:1}";;
	 8|127) keypress2="<BCK>";;
	 # Force return of single character #
	 #*) keypress2="$keypress";;
	  *) keypress2="${keypress:0:1}";;
 	esac
	return "${#keypress2}"
}

#----------------------------------------#
# Modified by Martinski W. [2026-Jul-27] #
#----------------------------------------#
DoRefresh()
{
#Refreshes the current edit line with cursor, header, and "more" arrows
#Input:
#	header = string displayed before edit line
#	st = edit string
#	offset = buffer offset within st (0 = start of st)
#	pos = cursor postion in buffer
#	bufsize = maximum size of edit buffer (must be less then console width/header/more cursors)
#Output:
#	buf = updated buffer

	buf="${st:$offset:$bufsize}"
	echo -ne "${startline}$clearline"
	echo -n "$header"

	if [ "$offset" -eq 0 ]
	then
		echo -n " "
	else
		echo -ne "$moreleft"
	fi
	echo -ne "$savecursor"
	echo -n "$buf"

	if [ "$((${#st} - offset))" -gt "$bufsize" ]
	then
		echo -ne "$moreright"
	fi
	echo -ne "$restorecursor"

	if [ "$pos" -gt 0 ]
	then
		echo -ne "$rightcursor1$pos$rightcursor2"
	fi
}

  #Start of EditLine function execution#

  stty -echo -icanon -icrnl time 0 min 0     #Read keyboard without blocking#
  st="$(echo "$st" | sed 's/\t/     /')"     #Remove any tabs from input string#
  cols="$(stty size | awk '{print $2}')"     #Console width#
  bufsize="$((cols - ${#header} - 10))"      #Line buffer size#
  offset=0              #Initial offset from edit string to buffer#
  pos=0                 #Initial cursor position in buffer#

  DoRefresh             #display header and edit string#

 while true
 do
	#DEBUG ONLY# set +x

	while true
	do GetKeyPress2 || break
	done

	#DEBUG ONLY# set -x

	case "$keypress2" in
	 "<ENT>" | "<DN>" | "<UP>")
		echo
		break;;
	 "<TAB>" | "^[")
		;;
	 "<END>")
		pos="$((${#buf}))"
		if [ "$((${#st} - offset))" -gt "$bufsize" ]
		then
			offset="$((${#st} - bufsize))"
		fi
		DoRefresh;;
	 "<HME>")
		pos=0
		offset=0
		DoRefresh;;
	 "<RT>")
		if [ "$pos" -eq "$bufsize" ]
		then
			offset="$((offset + 1))"
			pos="$((pos - 1))"
			DoRefresh
		fi
		if [ "$pos" -lt "${#buf}" ]
		then
			echo -ne "$right"
			pos="$((pos + 1))"
		fi;;
	 "<LF>")
		if [ "$pos" -gt 0 ]
		then
			echo -ne "$left"
			pos="$((pos - 1))"
		elif [ "$offset" -ne 0 ]
		then
			offset="$((offset - 1))"
			DoRefresh
		fi;;
	 "<DEL>")
		if [ $pos -eq $bufsize ]
		then
			offset="$((offset + 1))"
			pos="$((pos - 1))"
			DoRefresh
		fi
		if [ "$pos" -lt "${#buf}" ]
		then
			buf="${st:$offset:$((bufsize + 1))}"
			echo -ne "${savecursor}$clearline"
			echo -n "${buf:$((pos + 1))}"
			st="${st:0:$((offset + pos))}""${st:$((offset + pos + 1))}"
			buf="${st:$offset:$bufsize}"
			if [ "$((${#st} - offset))" -gt "$bufsize" ]
			then
				echo -ne "$moreright"
			fi
			echo -ne "$restorecursor"
		fi;;
	 "<BCK>")
		if [ $pos -eq 0 ] && [ $offset -ne 0 ]
		then
			offset="$((offset - 1))"
			pos=1
			DoRefresh
		fi
		if [ "$pos" -gt 0 ]
		then
			buf="${st:$offset:$((bufsize + 1))}"
			echo -ne "${left}${savecursor}$clearline"
			echo -n "${buf:$pos}"
			st="${st:0:$((offset + pos - 1))}""${st:$((offset + pos))}"
			buf="${st:$offset:$bufsize}"
			pos="$((pos - 1))"
			if [ "$((${#st} - offset))" -gt "$bufsize" ]
			then
				echo -ne "$moreright"
			fi
			echo -ne "$restorecursor"
		fi;;
	 *)
		if [ "${#keypress}" -eq 1 ]
		then
			keypress2="${keypress2:0:1}"
			if [ "$pos" -eq "$bufsize" ]
			then
				offset="$((offset + 1))"
				pos="$((pos - 1))"
				DoRefresh
			fi
			mr="$(( ${#buf} == $bufsize ? 1 : 0 ))"
			buf="${st:$offset:$((bufsize - 1))}"
			echo -n "$keypress2"
			echo -ne "${savecursor}$clearline"
			echo -n "${buf:$pos}"
			if [ "$mr" -eq 1 ]
			then
				echo -ne "$moreright"
			fi
			echo -ne "$restorecursor"
			st="${st:0:$((offset + pos))}""$keypress2""${st:$((offset + pos))}"
			buf="${st:$offset:$bufsize}"
			pos="$((pos + 1))"

		#handle multi-character paste#
		elif [ "${#keypress}" -gt 1 ]
		then
			i=0
			#iterate the paste sequence like a keyboard entry#
			while [ "$i" -lt "${#keypress}" ]
			do
				#Filter out unhandled control chars and escape sequences#
				num="$(printf "%d" "'${keypress:$i:1}")"
				case $num in
				 9 | 13) i="$((i + 1))"
					continue;;

				 [1-8] | 1[0-9] | 2[0-7])
					break;;
				 29 | 30 | 31 | 127)
					break;;
				esac

				if [ "$pos" -eq "$bufsize" ]
				then
					offset="$((offset + 1))"
					pos="$((pos - 1))"
					DoRefresh
				fi
				mr="$(( ${#buf} == $bufsize ? 1 : 0 ))"
				buf="${st:$offset:$((bufsize - 1))}"
				echo -n "${keypress:$i:1}"
				echo -ne "${savecursor}$clearline"
				echo -n "${buf:$pos}"
				if [ "$mr" -eq 1 ]
				then
					echo -ne "$moreright"
				fi
				echo -ne "$restorecursor"
				st="${st:0:$((offset + pos))}""${keypress:$i:1}""${st:$((offset + pos))}"
				buf="${st:$offset:$bufsize}"
				pos="$((pos + 1))"
				i="$((i + 1))"
			done
		fi;;
	esac

 done

    if [ -n "${stty_save:+xSETOKx}" ]
    then stty "$stty_save"  #Reset to original (e.g. blocking input)#
    fi
    return 0
}
#End-EditLine#
###############################################

##-------------------------------------##
## Added by Martinski W. [2026-Jun-18] ##
##-------------------------------------##
_CenterTextStr_()
{
    if [ $# -lt 2 ] || [ -z "$1" ] || [ -z "$2" ] || \
       ! echo "$2" | grep -qE '^[1-9][0-9]+$'
    then echo ; return 1
    fi
    local stringLen="${#1}"
    local space1Len="$((($2 - stringLen)/2))"
    local space2Len="$space1Len"
    local totalLen="$((space1Len + stringLen + space2Len))"

    if [ "$totalLen" -lt "$2" ]
    then space2Len="$((space2Len + 1))"
    elif [ "$totalLen" -gt "$2" ]
    then space1Len="$((space1Len - 1))"
    fi
    if [ "$space1Len" -gt 0 ] && [ "$space2Len" -gt 0 ]
    then printf "%*s%s%*s" "$space1Len" '' "$1" "$space2Len" ''
    else printf "%s" "$1"
    fi
}

#----------------------------------------#
# Modified by Martinski W. [2026-May-31] #
#----------------------------------------#
PromptYN()
{
	local yesORno  retCode=1  promptStr=""
	if [ $# -gt 0 ] && [ -n "$1" ]
	then promptStr="$1"
	fi

	while true
	do
		printf "$promptStr "
		read -r yesORno
		case "$yesORno" in
			[Nn]|No|no) yesORno=No
				retCode=1
				break
				;;
			[Yy]|Yes|yes) yesORno=Yes
				retCode=0
				break
				;;
			 *) printf "Please answer y or n"
				if [ -z "$promptStr" ]
				then printf ":"
				else printf "." ; echo
				fi
				;;
		esac
	done
	echo "$yesORno"
	return "$retCode"
}

#-------------------------------------#
# Added by Martinski W. [2026-May-31] #
#-------------------------------------#
_PressAnyKey_()
{
	! "$isInteractive" && return 0
	local promptStr
	if [ $# -gt 0 ] && [ -n "$1" ]
	then promptStr="$1"
	else promptStr="Press ANY key to continue..."
	fi
	printf "\n$promptStr"
	read -n1 -rs anyKEY ; echo
}

#-------------------------------------#
# Added by Martinski W. [2026-Jul-30] #
#-------------------------------------#
_CheckLogKnockFileSize_()
{
    if [ ! -s "$logKnockFPath" ]
    then return 1
    fi
    local fileSize
    fileSize="$(ls -1l "$logKnockFPath" | awk -F ' ' '{print $3}')"
    if [ "$fileSize" -gt "$logKnockSizeMAX" ]
    then
        cp -fp "$logKnockFPath" "${logKnockFPath}.BKUP"
        printf '' > "$logKnockFPath"
        "$isInteractive" && \
        printf "\nReset $logKnockFPath [$fileSize > $logKnockSizeMAX]\n"
    fi
}

#-------------------------------------#
# Added by Martinski W. [2026-Jul-30] #
#-------------------------------------#
_LogKnock_()
{
    if [ $# -eq 0 ] || [ -z "$1" ] || \
       [ "$logKnockEnabled" = "false" ]
    then return 1
    fi
    _CheckLogKnockFileSize_
    echo "$(date +"$logKnockTimeStamp") ${logTagStr}: $1" >> "$logKnockFPath"
}

#-------------------------------------#
# Added by Martinski W. [2026-May-18] #
#-------------------------------------#
_LogMsg_()
{
    if [ $# -lt 1 ] || [ -z "$1" ]
    then return 1
    fi
    local logPrioNum

    if [ $# -gt 1 ] && [ -n "$2" ] && \
       echo "$2" | grep -qE '^[1-6]$'
    then logPrioNum="$2"
    else logPrioNum="$pLogNOTIC"
    fi
    if "$isInteractive" && \
       { [ $# -lt 3 ] || [ "$3" != "NOECHO" ] ; }
    then
        if [ "$logPrioNum" -gt "$pLogWARNG" ]
        then printf "${1}\n"
        elif [ "$logPrioNum" -eq "$pLogWARNG" ]
        then printf "${WARNGct}${1}${CLEARct}\n"
        else printf "${ERRORct}${1}${CLEARct}\n"
        fi
    fi
    if [ $# -lt 3 ] || [ "$3" != "NOLOG" ]
    then
        logger -t "$logTagStr" -p "$logPrioNum" "$1"
    fi
}

_PrintMsg_() { "$isInteractive" && printf "$1" ; }

#-------------------------------------#
# Added by Martinski W. [2026-May-31] #
#-------------------------------------#
readonly pkCHAIN="PORTKNOCK"  #Custom FW Chain#
readonly portNUMregex="[1-9][0-9]{3,4}"
readonly protoFLregex="[:](T(CP)?|U(DP)?)"
readonly portT01regex="${portNUMregex}:T"
readonly portU01regex="${portNUMregex}:U"
readonly portTAGregex="${portNUMregex}_(TCP|UDP)"
readonly portDEFregex="${portNUMregex}(${protoFLregex})?"

#-------------------------------------#
# Added by Martinski W. [2026-May-31] #
#-------------------------------------#
_GetTaggedPortNumber_()
{
    if [ $# -eq 0 ] || [ -z "$1" ] || \
       ! echo "$1" | grep -qE "^${portDEFregex}$" || \
       [ "$(echo "$1" | awk -F':' '{print $1}')" -gt 65535 ] || \
       [ "$(echo "$1" | awk -F':' '{print $1}')" -lt "$MIN_KNOCK_PORT" ]
    then
        echo "$1" ; return 1
    fi
    local portTMP

    while true
    do
        if echo "$1" | grep -qE "^${portNUMregex}$"
        then
            portTMP="${1}_TCP"
            break
        fi
        if echo "$1" | grep -qE "^${portT01regex}$"
        then
            portTMP="$(echo "$1" | sed 's/:T/_TCP/')"
            break
        fi
        if echo "$1" | grep -qE "^${portU01regex}$"
        then
            portTMP="$(echo "$1" | sed 's/:U/_UDP/')"
            break
        fi
        portTMP="$(echo "$1" | sed 's/:/_/')"
        break
    done

    echo "$portTMP"
    return 0
}

#-------------------------------------#
# Added by Martinski W. [2026-May-18] #
#-------------------------------------#
_ValidatePortNumber_()
{
    local logARG=""
    if [ $# -gt 1 ] && [ -n "$2" ] && \
       echo "$2" | grep -qE '^(NOLOG|silent)$'
    then logARG="$2"
    fi

    if [ $# -eq 0 ] || [ -z "$1" ] || \
       ! echo "$1" | grep -qE "^${portDEFregex}$" || \
       [ "$(echo "$1" | awk -F':' '{print $1}')" -gt 65535 ] || \
       [ "$(echo "$1" | awk -F':' '{print $1}')" -lt "$MIN_KNOCK_PORT" ]
    then
        [ "$logARG" != "silent" ] && \
        _LogMsg_ "**ERROR**: INVALID port number [$1]" "$pLogERROR" "$logARG"
        return 1
    fi
    return 0
}

#-------------------------------------#
# Added by Martinski W. [2026-May-31] #
#-------------------------------------#
_CheckForDuplicatePorts_()
{
    local taggedPort  dupPortFound=false
    local tmpPortLIST  pNumber  foundCount  tagPortLIST

    dupPortLIST="" ; tagPortLIST=""

    for pNumber in $fullPortLIST
    do
        taggedPort="$(_GetTaggedPortNumber_ "$pNumber")"
        tagPortLIST="${tagPortLIST:+$tagPortLIST }$taggedPort"
    done
    fullPortLIST="$tagPortLIST"

    tmpPortLIST="$(echo "$fullPortLIST" | awk -v RS=' ' '{print}')"

    for pNumber in $fullPortLIST
    do
        foundCount="$(echo "$tmpPortLIST" | grep -cw "\b${pNumber}\b")"
        if [ "$foundCount" -gt 1 ]
        then
            dupPortFound=true
            tmpPortLIST="$(echo "$tmpPortLIST" | grep -vw "\b${pNumber}\b")"
            dupPortLIST="${dupPortLIST:+$dupPortLIST }$pNumber"
            "$isVerboseMode" && \
            _LogMsg_ "**ERROR**: Duplicate port [${pNumber//_/:}] found in the configuration file" "$pLogERROR"
        fi
    done

    "$dupPortFound" && return 0 || return 1
}

#-------------------------------------#
# Added by Martinski W. [2026-May-31] #
#-------------------------------------#
_CheckDupPortFound_()
{
    if [ $# -eq 0 ] || [ -z "$1" ]
    then return 0
    fi
    local tmpPortList=""  logARG=""
    local taggedPort  findCount  dupPortFound=false

    if [ $# -gt 1 ] && [ -n "$2" ] && \
       echo "$2" | grep -qE '^(NOLOG|silent)$'
    then logARG="$2"
    fi

    taggedPort="$(_GetTaggedPortNumber_ "$1")"
    if [ "${#dupPortLIST}" -gt 0 ] && \
       echo "$dupPortLIST" | grep -qw "\b${taggedPort}\b"
    then
        [ "$logARG" != "silent" ] && \
        _LogMsg_ "**ERROR**: Duplicate port [$1] was found" "$pLogERROR" "$logARG"
        return 0
    fi

    [ "${#fullPortLIST}" -eq 0 ] && return 0
    tmpPortList="$(echo "$fullPortLIST" | awk -v RS=' ' '{print}')"
    findCount="$(echo "$tmpPortList" | grep -cw "\b${taggedPort}\b")"
    if [ "$findCount" -gt 1 ]
    then
        [ "$logARG" != "silent" ] && \
        _LogMsg_ "**ERROR**: Duplicate port [$1] was found" "$pLogERROR" "$logARG"
        return 0
    fi
    return 1
}

#-------------------------------------#
# Added by Martinski W. [2026-May-31] #
#-------------------------------------#
_CheckInterface_()
{
    local logARG=""
    if [ $# -gt 1 ] && [ -n "$2" ] && \
       echo "$2" | grep -qE '^(NOLOG|silent)$'
    then logARG="$2"
    fi

    if [ $# -eq 0 ] || [ -z "$1" ] || \
       ! ifconfig "$1" >/dev/null 2>&1
    then
        [ "$logARG" != "silent" ] && \
        _LogMsg_ "*WARNING*: Interface [$1] is currently INACTIVE" "$pLogWARNG" "$logARG"
        return 1
    fi
    return 0
}

#-------------------------------------#
# Added by Martinski W. [2026-May-31] #
#-------------------------------------#
_Get_IFace_IPAddress_()
{
	if [ $# -eq 0 ] || [ -z "$1" ] ; then echo "ERROR" ; return 1 ; fi
	ifconfig "$1" | awk '{print $2}' | grep 'addr:' | awk -F':' '{print $2}'
}

#-------------------------------------#
# Added by Martinski W. [2026-May-31] #
#-------------------------------------#
_NormalizeCSVList_()
{
	if [ $# -eq 0 ] || [ -z "$1" ] ; then echo ; return 1 ; fi
	echo "$1" | sed 's/^ *//; s/ *$//; s/^,*//; s/,*$//; s/,,\+/,/g'
}

#-------------------------------------#
# Added by Martinski W. [2026-Jun-12] #
#-------------------------------------#
_CheckCustomFirewallRules_()
{
    if iptables -S INPUT | grep -qw "\b$pkCHAIN" && \
       iptables -S "$pkCHAIN" >/dev/null 2>&1 && \
       iptables -S "$pkCHAIN" | grep -q "\b$shScriptName"
    then return 0
    else return 1
    fi
}

#-------------------------------------#
# Added by Martinski W. [2026-Jun-12] #
#-------------------------------------#
_RemoveCustomFirewallRules_()
{
    local ruleNumLST  ruleNUM

    ruleNumLST="$(iptables -nL INPUT --line-numbers | grep -w "\b${pkCHAIN}\b" | awk '{print $1}' | sort -r)"
    if [ -n "$ruleNumLST" ]
    then
        ruleNumLST="$(echo "$ruleNumLST" | tr '\n' ' ' | sed 's/ *$/\n/')"
        for ruleNUM in $ruleNumLST
        do iptables -D INPUT "$ruleNUM" 2>/dev/null
        done
    fi
    if [ $# -gt 0 ] && [ "$1" = "INPUT" ]
    then return 0
    fi
    iptables -F "$pkCHAIN" 2>/dev/null
    if [ $# -gt 0 ] && [ "$1" = "ALL" ]
    then iptables -X "$pkCHAIN" 2>/dev/null
    fi
}

#----------------------------------------#
# Modified by Martinski W. [2026-Jun-06] #
#----------------------------------------#
#Verify everything is in its place#
CheckInstall()
{
	if [ ! -s "$shScriptFile" ]  || \
	   [ ! -s "$configFPath" ]   || \
	   [ ! -s "$profileAdd" ]    || \
	   [ ! -s "$firewallStart" ] || \
	   [ ! -s "$servicesStart" ] || \
	   ! grep -q "$shScriptFile" "$profileAdd"   || \
	   ! grep -q "$shScriptFile" "$servicesStart" || \
	   ! grep -q "$shScriptFile" "$firewallStart"
	then return 1
	fi
	return 0
}

#-------------------------------------#
# Added by Martinski W. [2026-Jul-30] #
#-------------------------------------#
_CheckBackgroundProcess_()
{
	if top -bn1 | grep -qE "[/]$shScriptName -loop" && \
	   top -bn1 | grep -qE "[/]$shScriptName -dmesgLog"
	then return 0
	fi
	return 1
}

#----------------------------------------#
# Modified by Martinski W. [2026-Jun-12] #
#----------------------------------------#
#Verify knock rules are in firewall and background process is running#
CheckStatus()
{
	if _CheckBackgroundProcess_ && \
	   _CheckCustomFirewallRules_
	then return 0
	else return 1
	fi
}

#-------------------------------------#
# Added by Martinski W. [2026-May-31] #
#-------------------------------------#
_CheckConfigurationFile_()
{
    local cfgLINE  thePORTx  theIFACE  theCMDx
    local portNumOK  activeIFaceOK  errorFound=false
    local portIFacesLst  portNumSeqLst  portListCount
    local isVerboseMode=true  silentARG=""

    if [ $# -gt 0 ] && [ "$1" = "silent" ]
    then
        silentARG="$1" ; isVerboseMode=false
    fi

    if [ ! -s "$configFPath" ]
    then
        "$isVerboseMode" && \
	    _LogMsg_ "**ERROR**: Missing configuration file [$configFPath]" "$pLogERROR"
	    return 1
    fi

    #To Check for Duplicate Ports#
    fullPortLIST=""  dupPortLIST=""

    while read -r cfgLINE
    do
        if [ -z "$cfgLINE" ] || \
           echo "$cfgLINE" | grep -qE '^[[:blank:]]*[#].*'
        then continue  #SKIP#
        fi
        cfgLINE="$(echo "$cfgLINE" | sed 's/  \+/  /')"
        thePORTx="$(echo "$cfgLINE" | awk -F' ' '{print $1}')"
        theIFACE="$(echo "$cfgLINE" | awk -F' ' '{print $2}')"
        theCMDx="$(echo "$cfgLINE" | awk -F' ' '{match($0, $3); print substr($0, RSTART)}')"

        if [ -z "$thePORTx" ] || [ -z "$theIFACE" ] || [ -z "$theCMDx" ]
        then
            errorFound=true
            "$isVerboseMode" && \
            _LogMsg_ "**ERROR**: The port knock entry [$cfgLINE] is INVALID" "$pLogERROR"
            continue
        fi

        if echo "$theCMDx" | grep -qE '^[[:blank:]]*[#].*'
        then
            errorFound=true
            "$isVerboseMode" && \
            _LogMsg_ "**ERROR**: The port knock command [$theCMDx] is INVALID" "$pLogERROR"
            continue
        fi

        thePORTx="$(_NormalizeCSVList_ "$thePORTx")"
        theIFACE="$(_NormalizeCSVList_ "$theIFACE")"
        portIFacesLst="$(echo "$theIFACE" | tr ',' ' ')"
        portNumSeqLst="$(echo "$thePORTx" | tr ',' ' ')"
        portListCount="$(echo "$thePORTx" | awk -F',' '{print NF}')"
        fullPortLIST="${fullPortLIST:+$fullPortLIST }$portNumSeqLst"
        activeIFaceOK=true ; portNumOK=true

        for pIFace in $portIFacesLst
        do
            if ! _CheckInterface_ "$pIFace" "$silentARG"
            then activeIFaceOK=false
            fi
        done
        for pNumber in $portNumSeqLst
        do
            if ! _ValidatePortNumber_ "$pNumber" "$silentARG"
            then portNumOK=false
            fi
        done

        if [ "$portListCount" -gt "$MULTI_PORT_KNOCK_MAX" ]
        then
            portNumOK=false
            "$isVerboseMode" && \
            _LogMsg_ "**ERROR**: INVALID number of ports [$thePORTx] found" "$pLogERROR"
        fi

        if [ "$portNumOK" = "false" ] || \
           [ "$activeIFaceOK" = "false" ]
        then
            errorFound=true
            "$isVerboseMode" && \
            _LogMsg_ "**ERROR**: The port knock entry [$cfgLINE] is INVALID" "$pLogERROR"
            "$isVerboseMode" && echo
        fi
    done < "$configFPath"

    if _CheckForDuplicatePorts_
    then errorFound=true
    fi

    if "$errorFound"
    then
        "$isVerboseMode" && \
        _LogMsg_ "**ERROR**: Configuration file [$configFPath] contains some errors" "$pLogERROR"
        "$isVerboseMode" && echo
    fi

    return 0
}

#-------------------------------------#
# Added by Martinski W. [2026-Jun-06] #
#-------------------------------------#
_CreateCustomFirewallRules_()
{
	local fullPortLIST=""  dupPortLIST=""
	local cfgLINE  thePORTS  theIFACE  theCMDx 
	local portIFacesLst  portNumSeqLst  portListCount
	local activeIFaceOK  portNumOK  pIFace  pNumber  thePort
	local isVerboseMode=true  silentARG=""  logMsg

	if [ $# -gt 0 ] && [ "$1" = "silent" ]
	then
		silentARG="$1" ; isVerboseMode=false
	fi

	if ! _CheckConfigurationFile_ "$silentARG"
	then return 1
	fi

	logMsg="Adding port knocking rules to firewall"
	if "$isVerboseMode"
	then
		_LogMsg_ "$logMsg" "$pLogWARNG" ; echo
	fi
	_LogKnock_ "$logMsg"

	if ! iptables -S "$pkCHAIN" >/dev/null 2>&1
	then iptables -N "$pkCHAIN"
	else iptables -F "$pkCHAIN" 2>/dev/null
	fi
	iptables -D "$pkCHAIN" -j RETURN 2>/dev/null
	iptables -I "$pkCHAIN" -j RETURN

	while read -r cfgLINE
	do
		if [ -z "$cfgLINE" ] || \
		   echo "$cfgLINE" | grep -qE '^[[:blank:]]*[#].*'
		then continue  #SKIP#
		fi
		cfgLINE="$(echo "$cfgLINE" | sed 's/  \+/  /')"
		thePORTS="$(echo "$cfgLINE" | awk -F' ' '{print $1}')"
		theIFACE="$(echo "$cfgLINE" | awk -F' ' '{print $2}')"
		theCMDx="$(echo "$cfgLINE" | awk -F' ' '{match($0, $3); print substr($0, RSTART)}')"

		if [ -z "$thePORTS" ] || [ -z "$theIFACE" ] || [ -z "$theCMDx" ] || \
		   echo "$theCMDx" | grep -qE '^[[:blank:]]*[#].*'
		then continue  #INVALID#
		fi

		thePORTS="$(_NormalizeCSVList_ "$thePORTS")"
		theIFACE="$(_NormalizeCSVList_ "$theIFACE")"
		portIFacesLst="$(echo "$theIFACE" | tr ',' ' ')"
		portNumSeqLst="$(echo "$thePORTS" | tr ',' ' ')"
		portListCount="$(echo "$thePORTS" | awk -F',' '{print NF}')"
		activeIFaceOK=true ; portNumOK=true

		for IFace in $portIFacesLst
		do
			if ! _CheckInterface_ "$IFace" silent
			then activeIFaceOK=true   #Allow FW Rule for INACTIVE IFace??#
			fi
		done

		for pNumber in $portNumSeqLst
		do
			if ! _ValidatePortNumber_ "$pNumber" silent
			then portNumOK=false
			fi
			if _CheckDupPortFound_ "$pNumber" silent
			then portNumOK=false
			fi
		done

		if [ "$portNumOK" = "false" ] || \
		   [ "$activeIFaceOK" = "false" ] || \
		   [ "$portListCount" -gt "$MULTI_PORT_KNOCK_MAX" ]
		then continue  #INVALID#
		fi

		for IFace in $portIFacesLst
		do
			if ! iptables -S INPUT | grep -qE "\-i $IFace -j ${pkCHAIN}$"
			then
				iptables -D INPUT -i "$IFace" -j "$pkCHAIN" 2>/dev/null
				iptables -I INPUT -i "$IFace" -j "$pkCHAIN"
			fi
		done

		for thePort in $portNumSeqLst
		do
			portN="$(echo "$thePort" | awk -F':' '{print $1}')"
			proto="$(echo "$thePort" | awk -F':' '{print $2}')"

			if [ -z "$proto" ] || [ "$proto" = "T" ]
			then proto="tcp"
			elif [ "$proto" = "U" ]
			then proto="udp"
			else proto="$(echo "$proto" | tr 'UDTCP' 'udtcp')"
			fi

			for IFace in $portIFacesLst
			do
				iptables -D "$pkCHAIN" -i "$IFace" -p "$proto" -m "$proto" --dport "$portN" -j LOG --log-prefix "$shScriptName " --log-level info 2>/dev/null
				iptables -I "$pkCHAIN" -i "$IFace" -p "$proto" -m "$proto" --dport "$portN" -j LOG --log-prefix "$shScriptName " --log-level info
			done
		done
	done < "$configFPath"

	return 0
}

#----------------------------------------#
# Modified by Martinski W. [2026-Jun-12] #
#----------------------------------------#
#Verify no missing firewall rules#
CheckFirewall()
{
	local fullPortLIST=""  dupPortLIST=""
	local cfgLINE  thePORTS  theIFACE  theCMDx
	local portIFacesLst  portNumSeqLst  portListCount
	local activeIFaceOK  portNumOK  pIFace  pNumber  thePort
	local pkTempFWR="${TEMP_DIR}/${scriptFNameTag}_FWRulesPK.TMP"
	local inTempFWR="${TEMP_DIR}/${scriptFNameTag}_FWRulesIN.TMP"

	if ! _CheckConfigurationFile_ silent
	then return 1
	fi

	#Save current firewall port knock rules#
	{
	   iptables -S INPUT | grep -w "\b${pkCHAIN}$"
	   iptables -S "$pkCHAIN" 2>/dev/null
	} > "$iptFW1"

	printf '' > "$iptFW2"
	printf '' > "$inTempFWR"
	echo "-A $pkCHAIN -j RETURN" > "$pkTempFWR"

	#Recreate rules from config file#
	while read -r cfgLINE
	do
		if [ -z "$cfgLINE" ] || \
		   echo "$cfgLINE" | grep -qE '^[[:blank:]]*[#].*'
		then continue  #SKIP#
		fi
		cfgLINE="$(echo "$cfgLINE" | sed 's/  \+/  /')"
		thePORTS="$(echo "$cfgLINE" | awk -F' ' '{print $1}')"
		theIFACE="$(echo "$cfgLINE" | awk -F' ' '{print $2}')"
		theCMDx="$(echo "$cfgLINE" | awk -F' ' '{match($0, $3); print substr($0, RSTART)}')"

		if [ -z "$thePORTS" ] || [ -z "$theIFACE" ] || [ -z "$theCMDx" ] || \
		   echo "$theCMDx" | grep -qE '^[[:blank:]]*[#].*'
		then continue  #INVALID#
		fi

		thePORTS="$(_NormalizeCSVList_ "$thePORTS")"
		theIFACE="$(_NormalizeCSVList_ "$theIFACE")"
		portIFacesLst="$(echo "$theIFACE" | tr ',' ' ')"
		portNumSeqLst="$(echo "$thePORTS" | tr ',' ' ')"
		portListCount="$(echo "$thePORTS" | awk -F',' '{print NF}')"
		activeIFaceOK=true ; portNumOK=true

		for IFace in $portIFacesLst
		do
			if ! _CheckInterface_ "$IFace" silent
			then activeIFaceOK=true   #Allow FW Rule for INACTIVE IFace??#
			fi
		done

		for pNumber in $portNumSeqLst
		do
			if ! _ValidatePortNumber_ "$pNumber" silent
			then portNumOK=false
			fi
			if _CheckDupPortFound_ "$pNumber" silent
			then portNumOK=false
			fi
		done

		if [ "$portNumOK" = "false" ] || \
		   [ "$activeIFaceOK" = "false" ] || \
		   [ "$portListCount" -gt "$MULTI_PORT_KNOCK_MAX" ]
		then continue  #INVALID#
		fi

		for IFace in $portIFacesLst
		do
			ruleStr="A INPUT -i $IFace -j $pkCHAIN"
			if ! grep -qx "\-$ruleStr" "$inTempFWR"
			then echo "-$ruleStr" >> "$inTempFWR"
			fi
		done

		for thePort in $portNumSeqLst
		do
			portN="$(echo "$thePort" | awk -F':' '{print $1}')"
			proto="$(echo "$thePort" | awk -F':' '{print $2}')"

			if [ -z "$proto" ] || [ "$proto" = "T" ]
			then proto="tcp"
			elif [ "$proto" = "U" ]
			then proto="udp"
			else proto="$(echo "$proto" | tr 'UDTCP' 'udtcp')"
			fi

			for IFace in $portIFacesLst
			do
			{
			    echo "-A $pkCHAIN -i $IFace -p $proto -m $proto --dport $portN -j LOG --log-prefix \"$shScriptName \" --log-level 6"
			} >> "$pkTempFWR"
			done
		done
	done < "$configFPath"

	echo "-N $pkCHAIN" >> "$pkTempFWR"
	cat "$inTempFWR" >> "$pkTempFWR"

	#FW Rules in REVERSE order for comparison#
	awk '{lines[NR]=$0} END {for (idx=NR; idx>0; idx--) print lines[idx]}' "$pkTempFWR" > "$iptFW2"
	rm -f "$pkTempFWR" "$inTempFWR"

	#Files should match#
	if cmp -s "$iptFW1" "$iptFW2"
	then
		rm -f "$iptFW1" "$iptFW2"
		return 0
	fi
	return 1
}

_VerifySignature_()
#Verify signature embedded in file sent as parameter with either of two known public keys
# 	or use public key sent as second parameter
{
legacycheck() {
	openssl list -signature-algorithms 2>/dev/null | grep -q SLH-DSA-SHA2-128s
	return $?
}
ossl() #openssl verify $key $signature $file
#Only use openssl 3.x syntax if present
{
if ! legacycheck; then
	openssl dgst -verify "$1" -keyform PEM -sha256 -signature "$2" "$3" >/dev/null 2>&1
else
	openssl pkeyutl -verify -pubin -inkey "$1" -rawin -in "$3" -sigfile "$2" >/dev/null 2>&1
fi
return $?
}

#Export public keys
cat <<EOF > $publickey1
-----BEGIN PUBLIC KEY-----
MDAwCwYJYIZIAWUDBAMUAyEA34eBRibjfyXerdhoPPLaMXEYPlecjdcAVWjjI63J
IDY=
-----END PUBLIC KEY-----
EOF
cat <<EOF > $publickey2
-----BEGIN PUBLIC KEY-----
MHYwEAYHKoZIzj0CAQYFK4EEACIDYgAECvYa3FqLkaBjhNPWDAPh/4U++ONiNrWb
3F5mCvIKK+HMzxpk34W1pku1s1vP+N+wb4giKo8YwAy31lR/Z9zpaesfU7WqdwQm
dsE4gFttodY8nQCGAkS7LBjBLzv0pigL
-----END PUBLIC KEY-----
EOF

local file=$1 #File to be verified with embedded signature

local silentARG=""
if [ $# -gt 1 ] && [ -n "$2" ]
then
	silentARG="$2"
fi

if ! [ -f $file ]
then
	[ "$silentARG" != "silent" ] && \
	echo "Error! File $file not found."
	return 1
fi

#Temporary files
local bn=$(basename $1)
local sigfile="${TEMP_DIR}/$bn.sig"
local sigfile2="${TEMP_DIR}/$bn.sig2"
local origfile="${TEMP_DIR}/unsigned_$bn"

sigtype="Signature\t"
local line="" signblocksz
if ! legacycheck || [ "$silentARG" == "leg" ]; then
	#Locate legacy signature block
	line=$(/bin/grep -n -F "#$signblockleg" $file\
   		| tail -n1 | cut -d: -f1)
	signblocksz=${#signblockleg}
	sigtype="Pre-Quantum Sig"
else
	#Locate normal signature block
	line=$(/bin/grep -n -F "#$signblock" $file\
   		| tail -n1 | cut -d: -f1)
	signblocksz=${#signblock}
fi
if [ -z $line ]; then
	[ "$silentARG" != "silent" ] && \
	echo "Error! Signature block not found."
	return 1
fi
local offset=$(head -n $((line - 1)) $file | wc -c)

#fix for files signed with missing final newline
local sigline=$(sed -n $line'p' $file)
offset=$((offset + ${#sigline} - $signblocksz - 1))

#Separate out original file and signing block
head -c $offset $file > $origfile
tail -c +$((offset + 1)) $file > $sigfile

#remove comment char # from signing block
sed -i 's/^#// ' $sigfile

#Protect against fake signing block with unallowed embedded code
#Re-add comment chars to new signing block
sed 's/^/#/' $sigfile > $sigfile2
#Verify original + new signing block equals signed file
if ! cat $origfile $sigfile2 | cmp -s - $file; then
	[ "$silentARG" != "silent" ] && \
	echo "Bad signature block"
	return 1
fi

#Convert base64 signature to binary
openssl base64 -d -in $sigfile -out $sigfile2
rm $sigfile

#Check if SLH-DSA-SHA2-128s sig
if [ $(wc -c < $sigfile2) -eq $pqsigsize ]; then
	#SLH-DSA-SHA2-128s signs hash of file
	mv $origfile $sigfile
	sha256sum $sigfile | cut -c1-64 > $origfile
	rm $sigfile
	sigtype="Post-Quantum Sig"
#Uncomment after 3.3.7
#elif legacycheck && ! [ "$silentARG" == "leg" ] && \
#	   ! [ -f "$silentARG" ]; then
#	[ "$silentARG" != "silent" ] && \
#	echo "Error! Post quantum signature block not found."
#	return 1
fi

#Verify signature if a public key was supplied
if [ -f "$silentARG" ]; then
	echo "Signing key has fingerprint:"
	openssl pkey -pubin -in $silentARG -outform DER | sha256sum
	echo
	echo "Public key info:"
	openssl pkey -in $silentARG -pubin -text -noout
	echo
	echo "Signature size:" $(wc -c < $sigfile2)
	echo
	#Verify signature of unsigned file with supplied public key
	ossl $silentARG $sigfile2 $origfile
	if [ $? -eq 0 ]; then
		rm $sigfile2
		rm $origfile
		echo "Good signature"
		return 0
	else
		echo "Verification failed!"
		return 1
	fi
fi

#Verify signature of unsigned file with public key 1
ossl $publickey1 $sigfile2 $origfile

if [ $? -eq 0 ]; then
	[ "$silentARG" != "silent" ] && \
	echo "Good signature with key 1"
else
        #Verify signature of unsigned file with public key 2
	ossl $publickey2 $sigfile2 $origfile
	if [ $? -eq 0 ]; then
		[ "$silentARG" != "silent" ] && \
		echo "Good signature with key 2"
	else
		[ "$silentARG" != "silent" ] && \
		echo "Verification failed!"
		return 1
	fi
fi
rm $sigfile2
rm $origfile
return 0
}

SignatureStatus()
{
	_VerifySignature_ $0 silent
	return $?
}

#----------------------------------------#
# Modified by Martinski W. [2026-Jun-06] #
#----------------------------------------#
ShowStatus()
{
	local isFirewallOK=false
	printf "Please wait..."
	CheckFirewall && isFirewallOK=true
	printf "\r"

	dashes="$(head -c 48 < /dev/zero | tr '\0' '-')"
	printf "${dashes}\n"
	printf "| Knock.sh: Router Commands for non-admin users\t|\n"
	printf "${dashes}\n"
	if CheckInstall
	then
		printf "| Install Status: ${GREENct}Installed${CLEARct}\t\t\t|\n"
	else
		printf "| Install Status: ${REDct}Knock not properly installed${CLEARct}\t|\n"
	fi
	printf "${dashes}\n"
	if CheckStatus
	then
		printf "|     Run Status: ${GREENct}Running & waiting for knocks${CLEARct}\t|\n"
	else
		printf "|     Run Status: Knock ${REDct}STOPPED${CLEARct}\t\t\t|\n"
	fi
	printf "${dashes}\n"
	if "$isFirewallOK"
	then
		printf "|Firewall Status: ${GREENct}All rules in place${CLEARct}\t\t|\n"
	else
		printf "|Firewall Status: ${REDct}MISSING RULE${CLEARct}. RESTART knock!\t|\n"
	fi
	printf "${dashes}\n"
	if SignatureStatus
	then
		printf "|  Verify Status: ${GREENct}Valid $sigtype ${CLEARct}\t|\n"
	else
		printf "|  Verify Status: ${REDct}BAD OR MISSING SIGNATURE!${CLEARct}\t|\n"
	fi
	printf "${dashes}\n\n"
	return
}

#-------------------------------------#
# Added by Martinski W. [2026-May-31] #
#-------------------------------------#
_DownloadFileFromRepo_()
{
   if [ $# -lt 3 ] || [ -z "$1" ] || [ -z "$2" ] || [ -z "$3" ]
   then return 1
   fi

   local srcFilePathURL="${1}/$2"
   local tempFilePathDL="${TEMP_DIR}/${2}.DL.$$.TMP"
   local theDestFName="$2"  theDestFPath="$3"
   local theMsgStr  logMsgStr  tryDLcount=1
   local curlRetCode  statusCODE  statusSTRx  httpStatusSTR

   if [ $# -gt 3 ] && [ -z "$4" ] && echo "$4" | grep -qE '^[1-3]$'
   then tryDLcount="$4"
   fi
   if [ -z "${urlDLmax:+xSETx}" ]
   then tryDLmax=1
   else tryDLmax="$urlDLmax"
   fi

   rm -f "$tempFilePathDL"
   printf '' > "$curlErrLogFile"
   printf '' > "$curlTmpLogFile"

   curl -LSs --retry 3 --retry-delay 5 --retry-connrefused \
   --connect-timeout 30 --max-time 60 \
   -w "${curlHTTPstatusStr}: %{http_code}\n" --stderr "$curlErrLogFile" \
   "$srcFilePathURL" --output "$tempFilePathDL" >> "$curlTmpLogFile"
   curlRetCode="$?"

   statusCODE="$curlRetCode"
   statusSTRx="Curl Status Code: $curlRetCode"
   httpStatusSTR="$(grep -oE "${curlHTTPstatusStr}: [4-5][0-9]{2,}" "$curlTmpLogFile")"

   if [ "$curlRetCode" -eq 0 ] && \
      [ -z "$httpStatusSTR" ] && [ -s "$tempFilePathDL" ]
   then
       mv -f "$tempFilePathDL" "$theDestFPath"
       dos2unix "$theDestFPath" ; chmod 644 "$theDestFPath"
   else
       if [ "$curlRetCode" -eq 0 ] && [ -n "$httpStatusSTR" ]
       then
           statusCODE="$(echo "$httpStatusSTR" | awk -F' ' '{print $2}')"
           statusSTRx="HTTP Status Code: $statusCODE"
       fi
       logMsgStr="**ERROR**: Unable to download the script file [$theDestFName] [${statusSTRx}]"
       theMsgStr="${REDct}**ERROR**${CLEARct}: Unable to download the script file ${REDct}${theDestFName}${CLEARct} [${MAGNTct}${statusSTRx}${CLEARct}]"
       _LogMsg_ "$logMsgStr" "$pLogERROR" NOECHO

       if [ "$tryDLcount" -eq "$tryDLmax" ] || "$isVerboseMode"
       then
           if [ -s "$curlErrLogFile" ]
           then echo ; cat "$curlErrLogFile"
           fi
           _PrintMsg_ "\n${theMsgStr}\n"
           if [ "$tryDLcount" -lt "$tryDLmax" ]
           then
               _PrintMsg_ "\nTrying again with a different URL...\n"
           fi
       fi
       rm -f "$tempFilePathDL"
   fi

   rm -f "$curlErrLogFile" "$curlTmpLogFile"
   return "$statusCODE"
}

#----------------------------------------#
# Modified by Martinski W. [2026-Jun-12] #
#----------------------------------------#
UpdateScript()
{
	local newVer  updateType

	banner
	if [ -f "$developFlag" ]
	then
		echo "On development branch."
		gitURL_REPO="$SCRIPT_URL_DEVL"
	fi
	rm -f "$versionFPath"

	if ! _DownloadFileFromRepo_ "$gitURL_REPO" "$versionFName" "$versionFPath"
	then
		printf "\nThe file ${REDct}${versionFName}${CLEARct} failed to download.\n"
		return 1
	fi
	newVer="$(cat "$versionFPath" | head -n1)"
	printf "Latest version: ${GREENct}${newVer}${CLEARct}\n"
	printf "Current version: ${GREENct}${REV}${CLEARct}\n"

	if [ $# -gt 0 ] && [ "$1" = "-force" ]
	then updateType="-force"
	else updateType="-check"
	fi

	if [ "$updateType" = "-force" ] || PromptYN "Proceed with update? (y/n):"
	then
		printf "\nDownloading...\n"
#		if ! _DownloadFileFromRepo_ "$gitURL_REPO" "$shScriptName" "$shScriptFile"
		if ! _DownloadFileFromRepo_ "$gitURL_REPO" "$shScriptName" "$shScriptFileUnverified"
		then
			printf "\nThe script ${REDct}${shScriptName}${CLEARct} was NOT updated. Download failed.\n"
			return 1
		fi

		if _VerifySignature_ "$shScriptFileUnverified" silent
		then
			printf "Verify Status: ${GREENct}Valid Signature${CLEARct}\n"
		else
			printf "Verify Status: ${REDct}BAD OR MISSING SIGNATURE!${CLEARct}\n"
			printf "\nThe script ${REDct}${shScriptName}${CLEARct} was NOT updated. Download failed.\n"
			return 1
		fi

		#Verification complete, continue with install
		cp "$shScriptFileUnverified" "$shScriptFile"

		chmod 755 "$shScriptFile"
		echo "Installing..."
		$shScriptFile -install "$updateType"
		echo "Restarting..."
		$shScriptFile -start -nobanner
		printf "Update completed.\n\n"
		$shScriptFile -version
		ShowStatus
		ShowConfig quietCheck
	else
		printf "\nNo update performed\n"
		return 1
	fi
	return 0
}

#----------------------------------------#
# Modified by Martinski W. [2026-Jul-27] #
#----------------------------------------#
EditPortKnockConfig()
{
	# Temporarily add newly edited port to "fullPortLIST" #
	# If a port is found more than once, it's a DUPLICATE #
	_AddModPortsToFullList_()
	{
		local pNumber  taggedPort
		local oldPortList  modPortList  tmpPortList

		#Same previous port entries#
		[ "$1" = "$2" ] && return 0

		tmpPortList="$(echo "$1" | sed 's/,/ /g')"
		oldPortList=""
		for pNumber in $tmpPortList
		do
			taggedPort="$(_GetTaggedPortNumber_ "$pNumber")"
			oldPortList="${oldPortList:+$oldPortList }$taggedPort"
		done

		tmpPortList="$(echo "$2" | sed 's/,/ /g')"
		modPortList=""
		for pNumber in $tmpPortList
		do
			taggedPort="$(_GetTaggedPortNumber_ "$pNumber")"
			modPortList="${modPortList:+$modPortList }$taggedPort"
		done

		#Same tagged port entries#
		[ "$oldPortList" = "$modPortList" ] && return 0

		for pNumber in $modPortList
		do
			if echo "$oldPortList" | grep -qw "\b${pNumber}\b"
			then continue
			fi
			fullPortLIST="${fullPortLIST:+$fullPortLIST }$pNumber"
		done
	}

	EditPortKnockEntry()
	{
		local linehelp1="$linehelp1g"
		local linehelp2="$linehelp2g"
		local linehelp3="$linehelp3g"
		local linehelp4="$linehelp4g"
		local pNumber  pIFace  allGood  portCount  linenum=1

		local cols="$(stty size | awk '{print $2}')"   #Console width#
		local dashes="+$(head -c "$((cols - 1))" </dev/zero | tr '\0' '-')"

		#Initial help#
		printf "\nEnter knock parameters below. Navigate w/ <UP> and <DN>, <SHIFT><INS> for clipboard paste, <ENT> when done.\n${dashes}\n"
		printf "|\n|\n|\n|\n\n\n${uprow1}${dashes}\r${uprow4}${uprow1}"  #Draw lower bounding box#

		while true
		do
			case $linenum in
			 1)
				printf "${dnrow4}${clearline}${linehelp1}${uprow4}"
				header="|      Comment:"
				st="$comment"
				EditLine
				[ -z "$st" ] && st="#"  #Check for blank output#
				comment="$st"
				if [ "$keypress2" = "<UP>" ]
				then
					printf "${uprow1}"
				else
					linenum=2
				fi
				;;
			 2)
				printf "${dnrow3}${clearline}${linehelp2}${uprow3}"
				header="|      Port(s):"
				st="$ports"
				EditLine
				[ -z "$st" ] && st="#"  #Check for blank output#
				st="$(_NormalizeCSVList_ "$st")"
				st="$(echo "$st" | tr 'udtcp' 'UDTCP')" #Capitaliize protocol letters#
				allGood=true
				portCount=0
				modPorts="$(echo "$st" | sed 's/,/ /g')"
				_AddModPortsToFullList_ "$ports" "$modPorts"
				for pNumber in $modPorts
				do
					portCount="$((portCount + 1))"
					if ! _ValidatePortNumber_ "$pNumber" silent
					then allGood=false
					fi
					if _CheckDupPortFound_ "$pNumber" silent
					then allGood=false
					fi
				done
				if [ "$portCount" -gt "$MULTI_PORT_KNOCK_MAX" ]
				then
					linehelp2="${wrapoff}| ${REDct}**ERROR**: INVALID number of ports [$st] found. Try again!${CLEARct}${wrapon}"
					printf "${uprow1}"
					continue
				fi
				if "$allGood"
				then
					linehelp2="$linehelp2g"
					ports="$st"
				else
					linehelp2="${wrapoff}| ${REDct}Port list [$st] is ${ERRORct}INVALID. Try again!${CLEARct}${wrapon}"
					printf "${uprow1}"
					continue
				fi

				if [ "$keypress2" = "<UP>" ]
				then
					printf "${uprow2}"
					linenum=1
				else
					linenum=3
				fi
				;;

			 3)
				printf "${dnrow2}${clearline}${linehelp3}${uprow2}"
				header="| Interface(s):"
				st="$interfaces"
				EditLine
				[ -z "$st" ] && st="#"  #Check for blank output#
				st="$(_NormalizeCSVList_ "$st")"
				allGood=true
				for pIFace in $(echo "$st" | sed 's/,/ /g')
				do
					if _CheckInterface_ "$pIFace" silent
					then continue
					fi
					allGood=false  #INACTIVE IFace#
				done
				if "$allGood"
				then
					linehelp3="$linehelp3g"
					interfaces="$st"  #ACTIVE IFace(s)#
				else
					linehelp3="${wrapoff}| ${REDct}Interface list [$st] is ${ERRORct}INVALID. Try again!${CLEARct}${wrapon}"
					printf "${uprow1}"
					continue
				fi

				if [ "$keypress2" = "<UP>" ]
				then
					printf "${uprow2}"
					linenum=2
				else
					linenum=4
				fi
				;;

			 4)
				printf "${dnrow1}${clearline}${linehelp4}${uprow1}"
				header="|      Command:"
				st="$cmd"
				EditLine
				[ -z "$st" ] && st="#"  #Check for blank output#
				allGood=true
				if [ -z "$st" ] || echo "$st" | grep -qE '^[[:blank:]]*[#].*'
				then
					allGood=false
				fi
				if "$allGood"
				then
					linehelp4="$linehelp4g"
					cmd="$st"
				else
					linehelp4="${wrapoff}| ${REDct}Command [$st] is ${ERRORct}INVALID. Try again!${CLEARct}${wrapon}"
					printf "${uprow1}"
					continue
				fi

				if [ "$keypress2" = "<UP>" ]
				then
					printf "${uprow2}"
					linenum=3
				elif [ "$keypress2" = "<DN>" ]
				then
					printf "${uprow1}"
					linenum=4
				else
					printf "${clearline}| ${GREENct}Saving parameters...${CLEARct}\n${dnrow1}"
					break
				fi
				;;
			esac

		done

		return 0
	}

	#Read configuration file into virtual array#
	commandNum=0
	cfgUpdated=false
	lastComment=""
	selectEdit=""
	#Check Duplicate Ports#
	fullPortLIST="" ; dupPortLIST=""
	tempPKnockRules="${TEMP_DIR}/${scriptFNameTag}_PKRules.TMP"

	while read -r thePORTS theIFACE theCMDx
	do
		if [ -z "$thePORTS" ]
		then
			lastComment=""
			continue
		fi
		if [ "$(echo "$thePORTS" | cut -c 1-1)" != "#" ]
		then
			#Load data into pseudo array#
			commandNum="$((commandNum + 1))"
			if [ -z "$lastComment" ]
			then
				eval comment$commandNum=""
			else
				eval comment$commandNum=\"$lastComment\"
				lastComment=""
			fi
			eval ports$commandNum=\"${thePORTS}\"
			eval interfaces$commandNum=\"${theIFACE}\"
			eval cmd$commandNum=\"${theCMDx}\"
		else
			lastComment="$(echo "$thePORTS $theIFACE $theCMDx" | cut -c 2- | sed 's/^ *//')"
		fi
	done < "$configFPath"
	commandCount="$commandNum"

	#Edit menu loop#
	while true
	do
		clear
		cols="$(stty size | awk '{print $2}')"  #Console width#
		dashes="$(head -c "$cols" </dev/zero | tr '\0' '-')"
		printf "\nPlease wait...\n"
		_CheckConfigurationFile_ silent

		{
			printf "\nThe following ports/interfaces will execute these router commands:\n"
			commandNum=0

			#Display virtual array#
			while [ "$commandNum" -lt "$commandCount" ]
			do
				commandNum="$((commandNum + 1))"
				comment="$(eval echo \"\$comment$commandNum\")"
				kPorts="$(eval echo \"\$ports$commandNum\")"
				IFaces="$(eval echo \"\$interfaces$commandNum\")"
				theCMD="$(eval echo \"\$cmd$commandNum\")"

				echo "$dashes"
				printf "Command ${GREENct}#%d${CLEARct}\n" "$commandNum"
				printf "-----------\n"
				printf "\t%s\n" "$comment"
				printf "\tPort(s): %s on %s\n" "$kPorts" "$IFaces"
				printf "\tCommand: %s\n" "$theCMD"

				kPorts="$(_NormalizeCSVList_ "$kPorts")"
				IFaces="$(_NormalizeCSVList_ "$IFaces")"
				portIFacesLst="$(echo "$IFaces" | tr ',' ' ')"
				portNumSeqLst="$(echo "$kPorts" | tr ',' ' ')"
				portListCount="$(echo "$kPorts" | awk -F',' '{print NF}')"
				activeIFaceOK=true ; portNumOK=true ; theCmdOK=true

				for pIFace in $portIFacesLst
				do
					if ! _CheckInterface_ "$pIFace" NOLOG
					then activeIFaceOK=false
					fi
				done

				for pNumber in $portNumSeqLst
				do
					if ! _ValidatePortNumber_ "$pNumber" NOLOG
					then portNumOK=false
					fi
					if _CheckDupPortFound_ "$pNumber" NOLOG
					then portNumOK=false
					fi
				done

				if [ "$portListCount" -gt "$MULTI_PORT_KNOCK_MAX" ]
				then
					portNumOK=false
					_LogMsg_ "**ERROR**: INVALID number of ports [$kPorts] found" "$pLogERROR" NOLOG
				fi

				if [ -z "$theCMD" ] || echo "$theCMD" | grep -qE '^[[:blank:]]*[#].*'
				then
					theCmdOK=false
					_LogMsg_ "**ERROR**: INVALID command [$theCMD] found" "$pLogERROR" NOLOG
				fi

				if [ "$theCmdOK" = "false" ] || \
				   [ "$portNumOK" = "false" ] || \
				   [ "$activeIFaceOK" = "false" ]
				then
					_LogMsg_ "**ERROR**: The port knock entry is INVALID" "$pLogERROR" NOLOG
					echo
					continue
				fi

				#Display URLs/Commands#
				portNx="$(echo "$kPorts" | awk -F',' '{print $1}')"
				pIFace="$(echo "$IFaces" | awk -F',' '{print $1}')"
				IFaceIPaddr="$(_Get_IFace_IPAddress_ "$pIFace")"

				if [ "$portListCount" -eq 1 ]
				then printf "\tURL/command to send port knock: "
				else printf "\tURL/command to initiate port knock sequence: "
				fi

				#Fix URL of new TCP/UDP tags#
				portNx2="$(echo "$portNx" | awk -F':' '{print $1}')"
				if echo "$portNx" | grep -q ':U'
				then
					printf "${GREENct}nc -vz -u %s %s${CLEARct}\n" "$IFaceIPaddr" "$portNx2"
				else
					printf "${GREENct}http://%s:%s${CLEARct}\n" "$IFaceIPaddr" "$portNx2"
				fi

				if [ "$portListCount" -gt 1 ]
				then
					pNumber=1
					while [ "$((++pNumber))" -le "$portListCount" ]
					do
						portNx="$(echo "$portNumSeqLst" | awk -v fn="$pNumber" -F' ' '{print $fn}')"

						if [ "$pNumber" -lt "$portListCount" ]
						then printf "\t\tWait $((INTERVAL * 3)) seconds to send next port knock: "
						else printf "\t\tWait $((INTERVAL * 3)) seconds to complete knock sequence: "
						fi

						#Fix URL of new TCP/UDP tags#
						portNx2="$(echo "$portNx" | awk -F':' '{print $1}')"
						if echo "$portNx" | grep -q ':U'
						then
							printf "${GREENct}nc -vz -u %s %s${CLEARct}\n" "$IFaceIPaddr" "$portNx2"
						else
							printf "${GREENct}http://%s:%s${CLEARct}\n" "$IFaceIPaddr" "$portNx2"
						fi
					done
				fi
				echo
			done
			echo "$dashes"
		} > "$tempPKnockRules"

		#Using "more" command for long config files#
		more "$tempPKnockRules"

		while true
		do
			printf "[${GREENct}E${CLEARct}]dit command, "
			printf "[${GREENct}A${CLEARct}]dd command, "
			printf "[${GREENct}D${CLEARct}]elete command, "
			printf "[${GREENct}Q${CLEARct}]uit? "
			printf "[${GREENct}e,a,d,q${CLEARct}]: "
			read -r selectEdit
			if echo "$selectEdit" | grep -qE '^[Qq]$'
			then break
			elif echo "$selectEdit" | grep -qE '^[AaDdEe]$'
			then echo ; break
			fi
		done

		case "$selectEdit" in
		 [Aa])
			#Add New Command#
			commandNum="$commandCount"
			comment="Example comment"
			ports=44444
			interfaces="br0"
			cmd="ls #example command"
			if [ "$commandNum" -gt 0 ]
			then
				ports="$(eval echo \"\$ports$commandNum\")"
				ports="$((ports + 1))"
				comment="$(eval echo \"\$comment$commandNum\")"
				interfaces="$(eval echo \"\$interfaces$commandNum\")"
				cmd="$(eval echo \"\$cmd$commandNum\")"
			fi
			commandNum="$((commandNum + 1))"
			commandCount="$commandNum"

			printf "Adding new Command ${GREENct}#%d${CLEARct}\n" "$commandNum"
			printf "----------------------\n"
			if EditPortKnockEntry
			then
				printf "\nSave changes to port knock entry? (${GREENct}y${CLEARct}=Yes, ${GREENct}n${CLEARct}=No):"
				if PromptYN
				then
					eval comment$commandNum=\"$comment\"
					eval ports$commandNum=\"$ports\"
					eval interfaces$commandNum=\"$interfaces\"
					eval cmd$commandNum=\"$cmd\"
					cfgUpdated=true
				else
					commandCount="$((commandCount - 1))"
				fi
			else
				commandCount="$((commandCount - 1))"
				printf "\nPort knock entry cannot be saved.\n"
				_PressAnyKey_
			fi
			;;

		 [Dd])
			#Delete Command#
			exitDelete=false
			while true
			do
				printf "Enter command number to delete [${GREENct}1-${commandCount}${CLEARct}, ${GREENct}e${CLEARct}=Exit]: "
				read -r commandNum
				if echo "$commandNum" | grep -qE '^(E|e|exit)$'
				then
					exitDelete=true
					break
				elif [ -n "$commandNum" ] && \
				     echo "$commandNum" | grep -qE '^[1-9][0-9]?$' && \
				     [ "$commandNum" -gt 0 ] && [ "$commandNum" -le "$commandCount" ]
				then
					break
				fi
			done

			if [ "$exitDelete" = "false" ]
			then
				printf "\nDelete knock entry ${REDct}#${commandNum}${CLEARct}? (${GREENct}y${CLEARct}=Yes, ${GREENct}n${CLEARct}=No):"
				if PromptYN
				then
					while [ "$commandNum" -lt "$commandCount" ]
					do
						commandnumold="$((commandNum + 1))"
						comment="$(eval echo \"\$comment$commandnumold\")"
						ports="$(eval echo \"\$ports$commandnumold\")"
						interfaces="$(eval echo \"\$interfaces$commandnumold\")"
						cmd="$(eval echo \"\$cmd$commandnumold\")"
						eval comment$commandNum=\"$comment\"
						eval ports$commandNum=\"$ports\"
						eval interfaces$commandNum=\"$interfaces\"
						eval cmd$commandNum=\"$cmd\"
						commandNum="$commandnumold"
					done
					commandCount="$((commandCount - 1))"
					cfgUpdated=true
				fi
			fi
			;;

		 [Ee])
			#Edit Existing Command#
			exitEdit=false
			while true
			do
				printf "Enter command number to edit [${GREENct}1-${commandCount}${CLEARct}, ${GREENct}e${CLEARct}=Exit]: "
				read -r commandNum
				if echo "$commandNum" | grep -qE '^(E|e|exit)$'
				then
					exitEdit=true
					break
				elif [ -n "$commandNum" ] && \
				     echo "$commandNum" | grep -qE '^[1-9][0-9]?$' && \
				     [ "$commandNum" -gt 0 ] && [ "$commandNum" -le "$commandCount" ]
				then
					break
				fi
			done

			if [ "$exitEdit" = "false" ]
			then
				comment="$(eval echo \"\$comment$commandNum\")"
				ports="$(eval echo \"\$ports$commandNum\")"
				interfaces="$(eval echo \"\$interfaces$commandNum\")"
				cmd="$(eval echo \"\$cmd$commandNum\")"
				clear
				printf "Editing Command ${GREENct}#%d${CLEARct}\n" "$commandNum"
				printf "-------------------\n"
				printf "\t%s\n" "$comment"
				printf "\tPort(s): %s on %s\n" "$ports" "$interfaces"
				printf "\tCommand: %s\n" "$cmd"
				printf "${dashes}\n"
				if EditPortKnockEntry
				then
					printf "\nSave changes to port knock entry? (${GREENct}y${CLEARct}=Yes, ${GREENct}n${CLEARct}=No):"
					if PromptYN
					then
						eval comment$commandNum=\"$comment\"
						eval ports$commandNum=\"$ports\"
						eval interfaces$commandNum=\"$interfaces\"
						eval cmd$commandNum=\"$cmd\"
						cfgUpdated=true
					fi
				else
					printf "\nPort knock entry cannot be saved.\n"
					_PressAnyKey_
				fi
			fi
			;;

		 [Qq]) break;;
		esac
	done

	echo
	rm -f "$tempPKnockRules"

	if "$cfgUpdated"
	then
		printf "Save changes to config file? (${GREENct}y${CLEARct}=Yes, ${GREENct}n${CLEARct}=No):"
		if PromptYN
		then
			echo -en "\nSaving configuration"
			echo "#$shScriptName configuration file" > "$configFPath"
			echo -e "\n#Format Port Number <space> Interface(s) [comma separated] <space> Command to execute [to end of line]\n" >> "$configFPath"

			#Write virtual array back to config file#
			commandNum=0
			while [ "$commandNum" -lt "$commandCount" ]
			do
				commandNum="$((commandNum + 1))"
				echo -n "..."$commandNum
				echo "$(eval echo \"#\$comment$commandNum\")" >> "$configFPath"
				echo $(eval echo \"\$ports$commandNum \$interfaces$commandNum \$cmd$commandNum\") >> "$configFPath"
				echo >> "$configFPath"
			done
			echo -e "\n\nNew config file:"
			echo "$dashes"
			more "$configFPath"
			echo "$dashes"
			_PressAnyKey_
		else
			echo
			cfgUpdated=false
		fi
	fi

	if [ $# -lt 2 ] || [ -z "$2" ]
	then
		banner
		echo "Thanks for using ${shScriptName}!"
	fi
	return 0
}

##-------------------------------------##
## Added by Martinski W. [2026-May-17] ##
##-------------------------------------##
readonly knockMutexFLock_FD=564
readonly knockMutexFLock_FN="${TEMP_DIR}/knockLoopDaemon.FLOCK"
knockMutexFLock_OK=false   #To check if/when we own the Lock#

_ReleaseMutexFLock_()
{
	if [ $# -gt 0 ] && \
	   [ "$1" = "checkLockOK" ] && \
	   [ "$knockMutexFLock_OK" = "false" ]
	then return 0
	fi
	touch "$knockLoopDaemonSEM"
	printf '' > "$knockMutexFLock_FN"
	flock -u "$knockMutexFLock_FD" 2>/dev/null
	eval exec "${knockMutexFLock_FD}>&-"
	knockMutexFLock_OK=false
}

_ValidateMutexFLock_()
{
    if [ ! -s "$knockMutexFLock_FN" ]
    then return 1
    fi
    local procInfo  procName  procIDno  procIDof=""

    procInfo="$(head -n1 "$knockMutexFLock_FN")"
    procName="$(echo "$procInfo" | cut -d'|' -f1)"
    procIDno="$(echo "$procInfo" | cut -d'|' -f2)"
    if [ -n "$procName" ] && [ -n "$procIDno" ]
    then procIDof="$(pidof "$procName")"
    fi
    if [ -z "$procIDof" ] || [ "$procIDno" -ne "$1" ]
    then return 1
    fi
    return 0
}

#---------------------------------------------------------------------#
# This is a mutually exclusive, non-blocking FLOCK mechanism used
# to prevent more than one Knock background daemon process running.
#---------------------------------------------------------------------#
_AcquireMutexFLock_()
{
    local retCode  procInfo  procName  procIDno  procIDof=""

    if [ -s "$knockMutexFLock_FN" ]
    then
        procInfo="$(head -n1 "$knockMutexFLock_FN")"
        procName="$(echo "$procInfo" | cut -d'|' -f1)"
        procIDno="$(echo "$procInfo" | cut -d'|' -f2)"
        if [ -n "$procName" ] && [ -n "$procIDno" ]
        then procIDof="$(pidof "$procName")"
        fi
        if [ -z "$procIDof" ] || \
           ! echo "$procIDof" | grep -qow "$procIDno"
        then
            _LogMsg_ "Stale Lock Found. Resetting Lock file..." "$pLogWARNG"
            _ReleaseMutexFLock_
        fi
    fi

    eval exec "${knockMutexFLock_FD}>$knockMutexFLock_FN"
    if flock -x -n "$knockMutexFLock_FD" 2>/dev/null
    then
        printf "$(basename "$0")|$$\n" > "$knockMutexFLock_FN"
        retCode=0 ; knockMutexFLock_OK=true
    else
        procInfo="$(head -n1 "$knockMutexFLock_FN")"
        if [ -n "$procInfo" ]
        then procInfo="$(echo "$procInfo" | sed 's/|/, PID=/')"
        fi
        _LogMsg_ "**ERROR**: Another process [$procInfo] has the Lock." "$pLogERROR"
        retCode=1 ; knockMutexFLock_OK=false
    fi

    return "$retCode"
}

#----------------------------------------#
# Modified by Martinski W. [2026-May-31] #
#----------------------------------------#
ShowConfig()
{
	local lastComment  commandNum=0  portNx  portNx2  IFaceIPaddr
	local portIFacesLst  portNumSeqLst  portListCount
	local activeIFaceOK  portNumOK  theCmdOK  pIFace  pNumber
	local fullPortLIST=""  dupPortLIST=""  silentARG=""

	if [ $# -gt 0 ] && [ "$1" = "quietCheck" ]
	then silentARG="silent"
	fi

	if ! _CheckConfigurationFile_ "$silentARG"
	then return 1
	fi

	lastComment=""
	printf "The following ports/interfaces will execute these router commands:\n\n"

	while read -r thePORTS theIFACE theCMDx
	do
		if [ -z "$thePORTS" ]
		then
			lastComment=""
			continue
		fi
		if [ "$(echo "$thePORTS" | cut -c 1-1)" != "#" ]
		then
			commandNum="$((commandNum + 1))"
			printf "Command ${GREENct}#%d${CLEARct}\n" "$commandNum"
			printf "-----------\n"
			if [ -n "$lastComment" ]
			then
				printf "\t%s\n" "$lastComment"
				lastComment=""
			fi
			printf "\tPort(s): %s on %s\n" "$thePORTS" "$theIFACE"
			printf "\tCommand: %s\n" "$theCMDx"

			thePORTS="$(_NormalizeCSVList_ "$thePORTS")"
			theIFACE="$(_NormalizeCSVList_ "$theIFACE")"
			portIFacesLst="$(echo "$theIFACE" | tr ',' ' ')"
			portNumSeqLst="$(echo "$thePORTS" | tr ',' ' ')"
			portListCount="$(echo "$thePORTS" | awk -F',' '{print NF}')"
			activeIFaceOK=true ; portNumOK=true ; theCmdOK=true

			for pIFace in $portIFacesLst
			do
				if ! _CheckInterface_ "$pIFace" NOLOG
				then activeIFaceOK=false
				fi
			done

			for pNumber in $portNumSeqLst
			do
				if ! _ValidatePortNumber_ "$pNumber" NOLOG
				then portNumOK=false
				fi
				if _CheckDupPortFound_ "$pNumber" NOLOG
				then portNumOK=false
				fi
			done

			if [ "$portListCount" -gt "$MULTI_PORT_KNOCK_MAX" ]
			then
				portNumOK=false
				_LogMsg_ "**ERROR**: INVALID number of ports [$thePORTS] found" "$pLogERROR" NOLOG
			fi

			if [ -z "$theCMDx" ] || echo "$theCMDx" | grep -qE '^[[:blank:]]*[#].*'
			then
				theCmdOK=false
				_LogMsg_ "**ERROR**: INVALID command [$theCMDx] found" "$pLogERROR" NOLOG
			fi

			if [ "$theCmdOK" = "false" ] || \
			   [ "$portNumOK" = "false" ] || \
			   [ "$activeIFaceOK" = "false" ]
			then
				_LogMsg_ "*WARNING*: The port knock entry may be ignored" "$pLogWARNG" NOLOG
				echo
				continue
			fi

			#Display URLs/Commands#
			portNx="$(echo "$thePORTS" | awk -F',' '{print $1}')"
			pIFace="$(echo "$theIFACE" | awk -F',' '{print $1}')"
			IFaceIPaddr="$(_Get_IFace_IPAddress_ "$pIFace")"

			if [ "$portListCount" -eq 1 ]
			then printf "\tURL/command to send port knock: "
			else printf "\tURL/command to initiate port knock sequence: "
			fi

			#Fix URL of new TCP/UDP tags#
			portNx2="$(echo "$portNx" | awk -F':' '{print $1}')"
			if echo "$portNx" | grep -q ':U'
			then
				printf "${GREENct}nc -vz -u %s %s${CLEARct}\n" "$IFaceIPaddr" "$portNx2"
			else
				printf "${GREENct}http://%s:%s${CLEARct}\n" "$IFaceIPaddr" "$portNx2"
			fi

			if [ "$portListCount" -gt 1 ]
			then
				pNumber=1
				while [ "$((++pNumber))" -le "$portListCount" ]
				do
					portNx="$(echo "$portNumSeqLst" | awk -v fn="$pNumber" -F' ' '{print $fn}')"

					if [ "$pNumber" -lt "$portListCount" ]
					then printf "\t\tWait $((INTERVAL * 3)) seconds to send next port knock: "
					else printf "\t\tWait $((INTERVAL * 3)) seconds to complete knock sequence: "
					fi

					#Fix URL of new TCP/UDP tags#
					portNx2="$(echo "$portNx" | awk -F':' '{print $1}')"
					if echo "$portNx" | grep -q ':U'
					then
						printf "${GREENct}nc -vz -u %s %s${CLEARct}\n" "$IFaceIPaddr" "$portNx2"
					else
						printf "${GREENct}http://%s:%s${CLEARct}\n" "$IFaceIPaddr" "$portNx2"
					fi
				done
			fi
			echo
		else
			lastComment="$(echo "$thePORTS $theIFACE $theCMDx" | cut -c 2- | sed 's/^ *//')"
		fi
	done < "$configFPath"
}

#-------------------------------------#
# Added by Martinski W. [2026-May-31] #
#-------------------------------------#
_MenuShowConfig_()
{
	banner
	ShowConfig quietCheck
	return 0
}

#-------------------------------------#
# Added by Martinski W. [2026-May-31] #
#-------------------------------------#
_WaitForCustomFirewallRules_()
{
	local sleepSecsNUM=0  sleepSecsMAX

	if [ $# -eq 0 ] || [ -z "$1" ] || \
	   ! echo "$1" | grep -qE '^[1-9][0-9]?$'
	then sleepSecsMAX=10
	else sleepSecsMAX="$1"
	fi

	while [ "$((sleepSecsNUM++))" -lt "$sleepSecsMAX" ]
	do
		sleep 1
		if _CheckCustomFirewallRules_
		then break
		fi
	done
}

#-------------------------------------#
# Added by Martinski W. [2026-Jun-06] #
#-------------------------------------#
#--------------------------------------------------------------#
# Even though Entware 'screen' utility is NO LONGER SUPPORTED,
# we need to make sure any rogue 'screen' process is STOPPED.
#--------------------------------------------------------------#
_StopBackground_ScreenProcess_()
{
	local sleepSecsNUM=0  sleepSecsMAX

	if [ $# -eq 0 ] || [ -z "$1" ] || \
	   ! echo "$1" | grep -qE '^[1-9][0-9]?$'
	then sleepSecsMAX=10
	else sleepSecsMAX="$1"
	fi

	/opt/sbin/screen -S knock -X quit >/dev/null
	sleep 1   #Allow time to terminate#

	while [ "$((sleepSecsNUM++))" -lt "$sleepSecsMAX" ]
	do
		sleep 1
		if /opt/sbin/screen -ls knock >/dev/null
		then continue
		fi
		break
	done

	if /opt/sbin/screen -ls knock >/dev/null
	then return 1
	else return 0
	fi
}

#-------------------------------------#
# Added by Martinski W. [2026-Jun-06] #
#-------------------------------------#
#--------------------------------------------------------------#
# Even though Entware 'screen' utility is NO LONGER SUPPORTED,
# we need to make sure any rogue 'screen' process is STOPPED.
#--------------------------------------------------------------#
_CheckAndStopBackground_ScreenProcess_()
{
	if [ -x /opt/sbin/screen ] && \
	   /opt/sbin/screen -ls knock >/dev/null
	then
		{ [ $# -eq 0 ] || [ -z "$1" ] ; } && \
		printf "An existing background process must be stopped first. Please wait...\n"
		_StopBackground_ScreenProcess_ 5
		return "$?"
	fi
	return 0
}

#-------------------------------------#
# Added by Martinski W. [2026-Jun-09] #
#-------------------------------------#
_StartBackground_DaemonProcess_()
{
	local sleepSecsNUM=0  sleepSecsMAX

	if [ $# -eq 0 ] || [ -z "$1" ] || \
	   ! echo "$1" | grep -qE '^[1-9][0-9]?$'
	then sleepSecsMAX=10
	else sleepSecsMAX="$1"
	fi

	nohup "$shScriptFile" -loop >/dev/null &
	sleep 2   #Allow time to initialize#

	while [ "$((sleepSecsNUM++))" -lt "$sleepSecsMAX" ]
	do
		sleep 1
		if top -bn1 | grep -qE "[/]$shScriptName -loop" && \
		   top -bn1 | grep -qE "[/]$shScriptName -dmesgLog"
		then break
		fi
	done
	return 0
}

#-------------------------------------#
# Added by Martinski W. [2026-Jun-06] #
#-------------------------------------#
_StopBackground_DaemonProcess_()
{
	local sleepSecsNUM=0  sleepSecsMAX

	if [ $# -eq 0 ] || [ -z "$1" ] || \
	   ! echo "$1" | grep -qE '^[1-9][0-9]?$'
	then sleepSecsMAX=10
	else sleepSecsMAX="$1"
	fi

	touch "$knockLoopDaemonSEM"
	sleep 1   #Allow time to terminate#

	while [ "$((sleepSecsNUM++))" -lt "$sleepSecsMAX" ]
	do
		sleep 1
		if top -bn1 | grep -qE "[/]$shScriptName -loop" || \
		   top -bn1 | grep -qE "[/]$shScriptName -dmesgLog"
		then continue
		fi
		break
	done

	if top -bn1 | grep -qE "[/]$shScriptName -loop" || \
	   top -bn1 | grep -qE "[/]$shScriptName -dmesgLog"
	then return 1
	else return 0
	fi
}

#-------------------------------------#
# Added by Martinski W. [2026-Jun-06] #
#-------------------------------------#
_CheckAndStopBackground_DaemonProcess_()
{
	if top -bn1 | grep -qE "[/]$shScriptName -loop" || \
	   top -bn1 | grep -qE "[/]$shScriptName -dmesgLog"
	then
		{ [ $# -eq 0 ] || [ -z "$1" ] ; } && \
		printf "An existing background process must be stopped first. Please wait...\n"
		_StopBackground_DaemonProcess_ 5
		return $?
	fi
	return 0
}

#----------------------------------------#
# Modified by Martinski W. [2026-Jun-12] #
#----------------------------------------#
_StartBackgroundProcess_()
{
	printf "\nPlease wait...\n"
	if ! _CheckConfigurationFile_
	then return 1
	fi
	local logMsg  retCode=0

	_RemoveCustomFirewallRules_ INPUT

    if [ $# -gt 0 ] && [ "$1" = "-menu" ]
	then
		_CreateCustomFirewallRules_ silent
	else
		service restart_firewall >/dev/null
		sleep 1
	fi

	#Make sure ONLY ONE background process will run#
	_CheckAndStopBackground_ScreenProcess_
	_CheckAndStopBackground_DaemonProcess_

	printf "Waiting to set firewall rules...\n"
	_WaitForCustomFirewallRules_ 5

	logMsg="Starting $shScriptName background process"
	_LogMsg_ "$logMsg" "$pLogWARNG" ; _LogKnock_ "$logMsg"
	printf "Please wait...\n"

	_StartBackground_DaemonProcess_ 5

	if CheckStatus
	then
		if [ $# -eq 0 ] || [ -z "$1" ]
		then
			banner
			printf "\nKnock.sh has started and is ready for port knocks\n\n"
			ShowConfig quietCheck
		else
			printf "Knock.sh has started and is ready for port knocks\n"
		fi
	else
		echo
		logMsg="**ERROR**: Cannot start $shScriptName background process"
		_LogMsg_ "$logMsg" "$pLogERROR" ; _LogKnock_ "$logMsg"
		echo
		retCode=1
	fi
	return "$retCode"
}

#----------------------------------------#
# Modified by Martinski W. [2026-Jun-08] #
#----------------------------------------#
_StopBackgroundProcess_()
{
	if [ $# -eq 0 ] || [ -z "$1" ]
	then
		banner
	fi
	local logMsg  bgProcStopOK=false

	echo
	logMsg="Stopping $shScriptName background process"
	_LogMsg_ "$logMsg" "$pLogWARNG" ; _LogKnock_ "$logMsg"
	printf "Please wait...\n"

	#Make sure to stop ALL background processes#
	if _CheckAndStopBackground_ScreenProcess_ silent && \
	   _CheckAndStopBackground_DaemonProcess_ silent
	then bgProcStopOK=true
	fi

	if "$bgProcStopOK"
	then
		printf "The $shScriptName background process was stopped\n"
		return 0
	else
		echo
		logMsg="**ERROR**: The $shScriptName background process was NOT stopped"
		_LogMsg_ "$logMsg" "$pLogERROR" ; _LogKnock_ "$logMsg"
		echo
		return 1
	fi
}

#-------------------------------------#
# Added by Martinski W. [2026-Sep-28] #
#-------------------------------------#
_InstallCustomSendEmailScript_()
{
   local retCode  urlDLcount  urlDLmax
   local tempScriptPathDL="${TEMP_DIR}/${SEND_EMAIL_SCRIPT_FNAME}.DL.$$.SH"

   _PrintMsg_ "\nInstalling the ${GREENct}${SEND_EMAIL_SCRIPT_TNAME}${CLEARct} script to handle email notifications..."

   retCode=1 ; urlDLcount=0 ; urlDLmax=2
   for theScriptURL in "$SEND_EMAIL_REPO_URL1" "$SEND_EMAIL_REPO_URL2"
   do
       urlDLcount="$((urlDLcount + 1))"
       if _DownloadFileFromRepo_ "$theScriptURL" "$SEND_EMAIL_SCRIPT_FNAME" "$tempScriptPathDL" "$urlDLcount"
       then
           retCode=0
           chmod 755 "$tempScriptPathDL"
           if ! $tempScriptPathDL -install -quiet
           then retCode=1
           fi
           break
       fi
   done

   [ "$retCode" -ne 0 ] && \
   _PrintMsg_ "\nThe script ${REDct}${SEND_EMAIL_SCRIPT_TNAME}${CLEARct} was NOT installed.\n\n"

   return "$retCode"
}

#-------------------------------------#
# Added by Martinski W. [2026-Sep-28] #
#-------------------------------------#
_CheckCustomSendEmailScript_()
{
   if [ ! -s "$SEND_EMAIL_SCRIPT_FPATH" ] || \
      [ ! -L "$SEND_EMAIL_SYMBLK_FPATH" ]
   then
       [ $# -gt 0 ] && shift
       _InstallCustomSendEmailScript_
   fi
   if [ $# -gt 0 ]
   then
       if [ "$1" = "-force" ]
       then $SEND_EMAIL_SYMBLK_FPATH -forceupdate
       else $SEND_EMAIL_SYMBLK_FPATH -checkupdate
       fi
   fi

   if [ -s "$SEND_EMAIL_SCRIPT_FPATH" ] && \
      [ -L "$SEND_EMAIL_SYMBLK_FPATH" ]
   then return 0
   else return 1
   fi
}

##-------------------------------------##
## Added by Martinski W. [2026-Sep-12] ##
##-------------------------------------##
_CheckEmailConfigFileFromAMTM_()
{
   local doShowMsg=true

   if [ $# -gt 0 ] && [ "$1" = "NOLOG" ]
   then doShowMsg=false
   fi

   # Initialize status first #
   email_ENABLEDopt=false
   email_CC_Addr_OK=false
   isEmailConfigEnabledInAMTM=false

   # AMTM Email Configuration file variables #
   FROM_NAME=""  TO_NAME=""  FROM_ADDRESS=""  TO_ADDRESS=""
   USERNAME=""  SMTP=""  PORT=""  PROTOCOL=""
   PASSWORD=""  emailPwEnc=""

   if [ ! -s "$AMTM_Mail_Conf_File" ] || [ ! -s "$AMTM_Mail_Pswd_File" ]
   then
       "$doShowMsg" && \
       _LogMsg_ "**ERROR**: Unable to send email notifications [No config file]." "$pLogWARNG"
       return 1
   fi

   . "$AMTM_Mail_Conf_File"

   if [ -z "$TO_NAME" ] || [ -z "$USERNAME" ] || \
      [ -z "$FROM_ADDRESS" ] || [ -z "$TO_ADDRESS" ] || \
      [ -z "$SMTP" ] || [ -z "$PORT" ] || [ -z "$PROTOCOL" ] || \
      [ -z "$emailPwEnc" ] || [ "$PASSWORD" = "PUT YOUR PASSWORD HERE" ]
   then
       "$doShowMsg" && \
       _LogMsg_ "**ERROR**: Unable to send email notification [Empty variables]." "$pLogWARNG"
       return 1
   fi

   email_CC_Name="$(_GetConfigOption_ EMAIL_CC_NAME)"
   email_CC_Addr="$(_GetConfigOption_ EMAIL_CC_ADDR)"
   email_FormatType="$(_GetConfigOption_ EMAIL_FORMAT_TYPE HTML)"
   email_ENABLEDopt="$(_GetConfigOption_ EMAIL_SEND_ENABLE false)"

   if [ "$email_FormatType" = "HTML" ]
   then isEmailFormatTypeHTML=true
   else isEmailFormatTypeHTML=false
   fi

   if [ -n "$email_CC_Name" ] && [ "$email_CC_Name" != "TBD" ] && \
      [ -n "$email_CC_Addr" ] && [ "$email_CC_Addr" != "TBD" ]
   then email_CC_Addr_OK=true
   else email_CC_Addr_OK=false
   fi

   isEmailConfigEnabledInAMTM=true
   return 0
}

#-------------------------------------#
# Added by Martinski W. [2026-Sep-12] #
#-------------------------------------#
#--------------------------------------------------------------#
# ARG1: The email Subject Line string.
# ARG2: The full path of file containing the email Body text.
# ARG3: The email Body Title Line string.
#--------------------------------------------------------------#
_SendEmailMsg_()
{
   local logMsgStr  theMsgStr

   if [ ! -s "$SEND_EMAIL_SCRIPT_FPATH" ] || \
      [ ! -L "$SEND_EMAIL_SYMBLK_FPATH" ]
   then
       logMsgStr="**ERROR**: The script [$SEND_EMAIL_SCRIPT_FNAME] is *NOT* installed."
       theMsgStr="${REDct}**ERROR**${CLEARct}: ${MAGNTct}The script [$SEND_EMAIL_SCRIPT_FNAME] is *NOT* installed.${CLEARct}"
       _PrintMsg_ "\n${theMsgStr}\n\n"
       _LogMsg_ "$logMsgStr" "$pLogERROR" NOECHO ; _LogKnock_ "$logMsgStr"
       return 1
   fi

   if [ $# -lt 3 ] || [ -z "$1" ] || [ -z "$2" ] || [ -z "$3" ]
   then
       _PrintMsg_ "\n${REDct}**ERROR**${CLEARct}: INSUFFICIENT email parameters\n"
       return 1
   fi
   if [ ! -s "$2" ]
   then
       _PrintMsg_ "\n${REDct}**ERROR**${CLEARct}: Email body contents file [$2] NOT found.\n"
       return 1
   fi

   local retCode  showErrorMsgs=false  emailFormat

   if "$isEmailFormatTypeHTML"
   then emailFormat="-html"
   else emailFormat="-ptext"
   fi
   [ "$email_CC_Addr_OK" = "false" ] && email_CC_Addr_OK=""

   $SEND_EMAIL_SYMBLK_FPATH "$emailFormat" -From="$emailSenderID" "$1" -Body="$2" \
         -Title="$3" ${email_CC_Addr_OK:+-CCName="$email_CC_Name" -CCEmail="$email_CC_Addr"}
   retCode="$?"

   if [ "$retCode" -eq 0 ]
   then
       theMsgStr="The email notification [${GREENct}${1}${CLEARct}] was sent successfully."
   else
       showErrorMsgs=true
       logMsgStr="**ERROR**: Failure to send email notification [$1] [Error Code: $retCode]."
       theMsgStr="${REDct}**ERROR**${CLEARct}: Failure to send email notification [${MAGNTct}${1}${CLEARct}] [${REDct}Error Code: ${retCode}${CLEARct}]."
       _LogKnock_ "$logMsgStr"
   fi

   if "$showErrorMsgs"
   then _PrintMsg_ "\n${theMsgStr}\n"
   fi
   return "$retCode"
}

#-------------------------------------#
# Added by Martinski W. [2026-Sep-12] #
#-------------------------------------#
#-----------------------------------------------------------#
# ARG1: Interface ID
# ARG2: Source IPv4 address
# ARG3: List of Port numbers
# ARG4: Command executed by the Port Knock
#-----------------------------------------------------------#
_SendKnockEmail_()
{
	if [ $# -lt 4 ] || [ -z "$1" ] || \
	   [ -z "$2" ] || [ -z "$3" ] || [ -z "$4" ]
	then
		_PrintMsg_ "\n${REDct}**ERROR**${CLEARct}: INSUFFICIENT arguments [$*]\n"
		return 1
	fi

	if ! _CheckCustomSendEmailScript_ || \
	   ! _CheckEmailConfigFileFromAMTM_
	then return 1
	fi

	local retCode
	local emailSubjectSTR="Port Knock Detected"
	local emailBodyTITLEx="Port Knock Command Sent"
	local emailBodyFPath="${tmpEmailBodyFPath}.SEND"

	{
	   printf "\nThe \"<b>${shScriptName}</b>\" script detected a port knock, and its associated command was executed.\n"
	   printf "\nInterface ID: <b>${1}</b>"
	   printf "\nSource IPv4 Address: <b>${2}</b>\n"

       if [ "${#3}" -le 25 ]
       then printf "Port Number(s): <b>${3}</b>"
       else printf "\nPort Number(s):\n<b>${3}</b>\n"
       fi
       if [ "${#4}" -le 25 ]
       then printf "\nCommand: <b>${4}</b>\n\n"
       else printf "\nCommand:\n<b>${4}</b>\n\n"
       fi
	} > "$emailBodyFPath"

	_SendEmailMsg_ "$emailSubjectSTR" "$emailBodyFPath" "$emailBodyTITLEx"
	retCode="$?"

	rm -f "$emailBodyFPath"
	return "$retCode"
}

#-------------------------------------#
# Added by Martinski W. [2026-Sep-13] #
#-------------------------------------#
_SendTestEmail_()
{
	if ! _CheckCustomSendEmailScript_ || \
	   ! _CheckEmailConfigFileFromAMTM_
	then return 1
	fi

	local retCode
	local emailSubjectSTR="TESTING Knock Email"
	local emailBodyTITLEx="TESTING Knock Email Notifications"
	local emailBodyFPath="${tmpEmailBodyFPath}.TEST"

	{
	   printf "\nThis is a <b>TEST</b> to check and verify if sending email notifications from"
	   printf " the \"<b>${shScriptName}</b>\" script is working well as currently configured.\n\n"
	} > "$emailBodyFPath"

	_SendEmailMsg_ "$emailSubjectSTR" "$emailBodyFPath" "$emailBodyTITLEx"
	retCode="$?"

	rm -f "$emailBodyFPath"
	return "$retCode"
}

_EscapeChars_()
{ printf "%s" "$1" | sed 's/[][\/{}()$|.*^&+-]/\\&/g' ; }

#-------------------------------------#
# Added by Martinski W. [2026-Jun-07] #
#-------------------------------------#
_SetConfigOption_()
{
	if [ $# -lt 2 ] || [ -z "$1" ] || [ -z "$2" ]
	then return 1
	fi
	local newVal

	if [ ! -d "$INSTALL_DIR" ]
	then
		mkdir -p "$INSTALL_DIR"
	fi
	if [ ! -f "$optConfFile" ]
	then printf '' > "$optConfFile"
	fi
	chmod 644 "$optConfFile"

	#Get a "clean" string for 'grep' & 'sed'#
	newVal="$(_EscapeChars_ "$2")"

	if ! grep -qE "^${1}=.*" "$optConfFile"
	then
		if [ "$2" = 'TBD' ]
		then echo "${1}=''" >> "$optConfFile"
		elif printf '%s\n' "$2" | grep -qE '^(true|false)$'
		then echo "${1}=${2}" >> "$optConfFile"
		else echo "${1}='${2}'" >> "$optConfFile"
		fi
	elif ! grep -qE "^${1}=$newVal" "$optConfFile"
	then
		if [ "$2" = 'TBD' ]
		then
			sed -i "s/^${1}=.*/${1}=''/" "$optConfFile"
		elif printf '%s\n' "$2" | grep -qE '^(true|false)$'
		then
			sed -i "s/^${1}=.*/${1}=${2}/" "$optConfFile"
		else
			sed -i "s/^${1}=.*/${1}='${newVal}'/" "$optConfFile"
		fi
	fi
	return 0
}

#-------------------------------------#
# Added by Martinski W. [2026-Jun-07] #
#-------------------------------------#
_GetConfigOption_()
{
	if [ $# -eq 0 ] || [ -z "$1" ]
	then echo ; return 1
	fi
	local keyPair  keyValue  defValue=""

	if [ $# -gt 1 ] && [ -n "$2" ]
	then defValue="$2"
	fi
	if [ ! -d "$INSTALL_DIR" ]
	then
		echo "$defValue"
		return 1
	fi
	if [ ! -f "$optConfFile" ]
	then printf '' > "$optConfFile"
	fi
	chmod 644 "$optConfFile"

	keyPair="$(grep -m1 -E "^${1}=.*" "$optConfFile")"
	if [ -z "$keyPair" ]
	then
		if [ -z "$defValue" ]
		then echo "${1}=''" >> "$optConfFile"
		else echo "${1}=$defValue" >> "$optConfFile"
		fi
		echo "$defValue"
	else
		keyValue="$(echo "$keyPair" | cut -d'=' -f2- | sed "s/['\"]//g")"
		[ "$keyValue" = 'TBD' ] && keyValue=''
		printf '%s\n' "$keyValue"
	fi
	return 0
}

#-------------------------------------#
# Added by Martinski W. [2026-Jul-30] #
#-------------------------------------#
_LogKnockOption_()
{
    case "$1" in
        enable)
            logKnockEnabled=true
            configOptsUpdated=true
            _SetConfigOption_ LOG_KNOCK_ENABLE true
            ;;
        disable)
            logKnockEnabled=false
            configOptsUpdated=true
            _SetConfigOption_ LOG_KNOCK_ENABLE false
            ;;
        check)
            logKnockEnabled="$(_GetConfigOption_ LOG_KNOCK_ENABLE false)"
            "$logKnockEnabled" && return 0 || return 1
            ;;
         *) #IGNORE#
            ;;
    esac
}

#-------------------------------------#
# Added by Martinski W. [2026-May-31] #
#-------------------------------------#
_InvalidMenuOptionHandler_()
{
	if [ -n "$menuSelection" ]
	then printf "\n Invalid input [${REDct}${menuSelection}${CLEARct}]"
	fi
	printf "\n Select a valid menu option.\n"
	_PressAnyKey_
}

# Configuration Settings #
logKnockEnabled="$(_GetConfigOption_ LOG_KNOCK_ENABLE false)"

#------------------------------------------------------#
# The Entware 'screen' utility is NO LONGER SUPPORTED.
# Remove the var setting from the configuration file.
#------------------------------------------------------#

#Fix for missing file 18NOV2026
if [ -f "$optConfFile" ] && grep -qE '^USE_EW_SCREEN=.*' "$optConfFile"
then sed -i '/^USE_EW_SCREEN=.*/d' "$optConfFile"
fi

#-------------------------------------#
# Added by Martinski W. [2026-Sep-12] #
#-------------------------------------#
email_CC_Name="$(_GetConfigOption_ EMAIL_CC_NAME)"
email_CC_Addr="$(_GetConfigOption_ EMAIL_CC_ADDR)"
email_FormatType="$(_GetConfigOption_ EMAIL_FORMAT_TYPE HTML)"
email_ENABLEDopt="$(_GetConfigOption_ EMAIL_SEND_ENABLE false)"

_InvalidEmailOptionHandler_()
{
	printf "\n The email notification options are NOT available."
	printf "\n AMTM email configuration file must be set up first.\n"
	_PressAnyKey_
}

_ToggleEmailNotifications_()
{
	if ! "$email_ENABLEDopt"
	then _SetConfigOption_ EMAIL_SEND_ENABLE true
	else _SetConfigOption_ EMAIL_SEND_ENABLE false
	fi
	configOptsUpdated=true
	email_ENABLEDopt="$(_GetConfigOption_ EMAIL_SEND_ENABLE false)"
}

_ToggleEmailFormatType_()
{
	if ! "$isEmailFormatTypeHTML"
	then _SetConfigOption_ EMAIL_FORMAT_TYPE HTML
	else _SetConfigOption_ EMAIL_FORMAT_TYPE PlainText
	fi
	email_FormatType="$(_GetConfigOption_ EMAIL_FORMAT_TYPE HTML)"
	if [ "$email_FormatType" = "HTML" ]
	then isEmailFormatTypeHTML=true
	else isEmailFormatTypeHTML=false
	fi
}

#-------------------------------------#
# Added by Martinski W. [2026-Sep-13] #
#-------------------------------------#
_SetSecondaryEmailAddress_()
{
   local currCC_NameOpt  currCC_AddrOpt
   local nextCC_NameOpt  nextCC_AddrOpt
   local currCC_NameStr="Current Name/Alias:"
   local currCC_AddrStr="Current Address:"
   local invalidChars='[][" *?\\]'   #Avoid parsing issues#
   local menuExitStr="${GREENct}e${CLEARct}=Go back"
   local clearOptStr="${GREENct}C${CLEARct}=Clear/Remove Setting"
   local doReturnToMenu  doClearSetting  minCharLen  maxCharLen  curCharLen

   currCC_NameOpt="$(_GetConfigOption_ EMAIL_CC_NAME)"
   currCC_AddrOpt="$(_GetConfigOption_ EMAIL_CC_ADDR)"

   if [ -z "$currCC_AddrOpt" ] || [ "$currCC_AddrOpt" = "TBD" ]
   then
       nextCC_AddrOpt=""  currCC_AddrOpt=""
       currCC_AddrStr="Currently ${YELLWct}NONE${CLEARct}"
   else
       nextCC_AddrOpt="$currCC_AddrOpt"
       currCC_AddrStr="$currCC_AddrStr ${GREENct}${currCC_AddrOpt}${CLEARct}"
   fi
   currCC_AddrStr="$(echo "$currCC_AddrStr" | sed 's/%/%%/g')"

   userInput=""
   minCharLen=10
   maxCharLen=64
   doReturnToMenu=false
   doClearSetting=false

   while true
   do
       printf "\nEnter a secondary email address to receive email notifications.\n"
       if [ -z "$currCC_AddrOpt" ]
       then printf "[${menuExitStr}]\n"
       else printf "[${menuExitStr}] [${clearOptStr}]\n"
       fi
       printf "[${currCC_AddrStr}]:  "
       read -r userInput

       [ -z "$userInput" ] && break

       if printf '%s\n' "$userInput" | grep -qE '^(e|exit|Exit)$'
       then doReturnToMenu=true ; break ; fi

       if printf '%s\n' "$userInput" | grep -qE '^(C|c)$'
       then doClearSetting=true ; break ; fi

       if ! printf '%s\n' "$userInput" | grep -qE '.+[@].+'
       then
           printf "\n${REDct}INVALID input.${CLEARct}\n"
           printf "Ampersand character [${GREENct}@${CLEARct}] was NOT found, or it's found at the wrong place.\n"
           _PressAnyKey_ ; echo
           continue
       fi

       # Catch invalid chars that may cause parsing errors #
       if printf '%s\n' "$userInput" | grep -qE "$invalidChars"
       then
           printf "\n${REDct}INVALID input.${CLEARct}\n"
           printf "One or more invalid characters were found.\n"
           _PressAnyKey_ ; echo
           continue
       fi

       curCharLen="${#userInput}"
       if [ "$curCharLen" -lt "$minCharLen" ] || [ "$curCharLen" -gt "$maxCharLen" ]
       then
           printf "\n${REDct}INVALID input length${CLEARct} "
           printf "[Minimum=${GREENct}${minCharLen}${CLEARct}, Maximum=${GREENct}${maxCharLen}${CLEARct}]\n"
           _PressAnyKey_ ; echo
           continue
       fi

       nextCC_AddrOpt="$userInput"
       break
   done

   if "$doReturnToMenu" || \
      { [ -z "$nextCC_AddrOpt" ] && [ -z "$currCC_AddrOpt" ] ; }
   then return 0 ; fi   ##NO Change##

   if "$doClearSetting" || \
      { [ -z "$nextCC_AddrOpt" ] && [ -n "$currCC_AddrOpt" ] ; }
   then
       _SetConfigOption_ EMAIL_CC_NAME TBD
       _SetConfigOption_ EMAIL_CC_ADDR TBD
       printf "\nThe secondary email address and associated name/alias were removed successfully.\n"
       _PressAnyKey_
       return 0
   fi

   if [ -z "$currCC_NameOpt" ] || [ "$currCC_NameOpt" = "TBD" ]
   then
       currCC_NameOpt=""
       nextCC_NameOpt="${nextCC_AddrOpt%%@*}"
       currCC_NameStr="$currCC_NameStr ${GREENct}${nextCC_NameOpt}${CLEARct}"
   else
       nextCC_NameOpt="$currCC_NameOpt"
       currCC_NameStr="$currCC_NameStr ${GREENct}${currCC_NameOpt}${CLEARct}"
   fi
   currCC_NameStr="$(echo "$currCC_NameStr" | sed 's/%/%%/g')"

   userInput=""
   minCharLen=6
   maxCharLen=64
   doReturnToMenu=false

   while true
   do
       printf "\nEnter a name or alias for the secondary email address.\n"
       printf "[${menuExitStr}]\n[${currCC_NameStr}]:  "
       read -r userInput

       if [ -z "$userInput" ] || \
          printf '%s\n' "$userInput" | grep -qE '^(e|exit|Exit)$'
       then doReturnToMenu=true ; break ; fi

       # Catch invalid chars that may cause parsing errors #
       if printf '%s\n' "$userInput" | grep -qE "$invalidChars"
       then
           printf "\n${REDct}INVALID input.${CLEARct}\n"
           printf "One or more invalid characters were found.\n"
           _PressAnyKey_ ; echo
           continue
       fi

       curCharLen="${#userInput}"
       if [ "$curCharLen" -lt "$minCharLen" ] || [ "$curCharLen" -gt "$maxCharLen" ]
       then
           printf "\n${REDct}INVALID input length${CLEARct} "
           printf "[Minimum=${GREENct}${minCharLen}${CLEARct}, Maximum=${GREENct}${maxCharLen}${CLEARct}]\n"
           _PressAnyKey_ ; echo
           continue
       fi

       nextCC_NameOpt="$userInput"
       break;
   done

   if [ "$nextCC_NameOpt" = "$currCC_NameOpt" ] && \
      [ "$nextCC_AddrOpt" = "$currCC_AddrOpt" ]
   then
       printf "\nThe secondary email address and associated name/alias remain unchanged.\n"
   else
       _SetConfigOption_ EMAIL_CC_NAME "$nextCC_NameOpt"
       _SetConfigOption_ EMAIL_CC_ADDR "$nextCC_AddrOpt"
       printf "\nThe secondary email address and associated name/alias were updated successfully.\n"
   fi
   _PressAnyKey_
   return 0
}

#-------------------------------------#
# Added by Martinski W. [2026-Sep-13] #
#-------------------------------------#
_AdditionalOptionsMenu_()
{
	local menuSelection=""  logKnockSTATUS  logKnockENABLE
	local statusSTR  numberCT  optionCT  configOptsUpdated=false

	while true
	do
		banner
        printf "\n     ${BOLDUNDERLN}${GREENct}Additional Options${CLEARct}\n"

		if _LogKnockOption_ check
		then
			logKnockENABLE=true
			logKnockSTATUS="${MAGNTct}ENABLED"
		else
			logKnockENABLE=false
			logKnockSTATUS="${YELLWct}DISABLED"
		fi
		printf "\n ${GREENct} 1${CLEARct}. Toggle debug log of port knocks"
		printf "\n     [Currently ${logKnockSTATUS}${CLEARct}]\n"
		"$logKnockENABLE" && \
        printf "     [${GREENct}${logKnockFPath}${CLEARct}]\n"

        _CheckEmailConfigFileFromAMTM_ NOLOG
        if "$isEmailConfigEnabledInAMTM"
        then numberCT="$GREENct" ; optionCT=' '
        else numberCT="$GRAYEDct" ; optionCT="$GRAYEDct "
        fi

		printf "\n ${numberCT} 2${CLEARct}.${optionCT}Toggle email notifications for port knocks ${CLEARct}\n"
        if "$isEmailConfigEnabledInAMTM"
        then
            if "$email_ENABLEDopt"
            then statusSTR="${GREENct}ENABLED"
            else statusSTR="${REDct}DISABLED"
            fi
            printf "     [Currently ${statusSTR}${CLEARct}]\n"
        fi

        printf "\n ${numberCT} 3${CLEARct}.${optionCT}Toggle email format type ${CLEARct}\n"
        if "$isEmailConfigEnabledInAMTM"
        then
            if "$isEmailFormatTypeHTML"
            then statusSTR="${GREENct}HTML"
            else statusSTR="${MAGNTct}Plain Text"
            fi
            printf "     [Currently: ${statusSTR}${CLEARct}]\n"
        fi

        printf "\n ${numberCT} 4${CLEARct}.${optionCT}Set email secondary address ${CLEARct}\n"
        if "$isEmailConfigEnabledInAMTM"
        then
            if "$email_CC_Addr_OK"
            then
			    printf "     [Current Name/Alias: ${GREENct}%s${CLEARct}]\n" "$email_CC_Name"
			    printf "     [Current 2nd Address: ${GREENct}%s${CLEARct}]\n" "$email_CC_Addr"
            else
			    printf "     [Currently ${YELLWct}NONE${CLEARct}]\n"
            fi
        fi

        if "$email_ENABLEDopt"
        then numberCT="$GREENct" ; optionCT=' '
        else numberCT="$GRAYEDct" ; optionCT="$GRAYEDct "
        fi
        printf "\n ${numberCT} 5${CLEARct}.${optionCT}Test email notification setup ${CLEARct}\n"

		printf "\n  ${GREENct}e${CLEARct}. Back to Main Menu\n\n"
		printf " Enter selection: "
		read -r menuSelection

		case "$menuSelection" in
			1)
				if [ "$logKnockEnabled" = "false" ]
				then _LogKnockOption_ enable
				else _LogKnockOption_ disable
				fi
				;;
			2)
				if "$isEmailConfigEnabledInAMTM"
				then _ToggleEmailNotifications_
				else _InvalidEmailOptionHandler_
				fi
				;;
			3)
				if "$isEmailConfigEnabledInAMTM"
				then _ToggleEmailFormatType_
				else _InvalidEmailOptionHandler_
				fi
				;;
			4)
				if "$isEmailConfigEnabledInAMTM"
				then _SetSecondaryEmailAddress_
				else _InvalidEmailOptionHandler_
				fi
				;;
			5)
				if "$email_ENABLEDopt"
				then
                    _SendTestEmail_
				else
                    printf "\n The option to test email notifications is NOT available."
                    printf "\n Email notifications for port knocks must be ${GREENct}ENABLED${CLEARct} first.\n"
				fi
                _PressAnyKey_
				;;
			[Ee]) break ;;
			*) _InvalidMenuOptionHandler_
				;;
		esac
	done

    [ "$configOptsUpdated" = "false" ] && return 0

    if _CheckBackgroundProcess_
    then
        printf "\n ${MAGNTct}**NOTICE**${CLEARct}"
        printf "\n Make sure to restart the knock background process so that"
        printf "\n the modified configuration option values can take effect.\n"
        printf "\n Would you like to restart the background process now? (y/n):"
        if PromptYN
        then _StartBackgroundProcess_ -menu
        fi
        _PressAnyKey_
    fi
}

#----------------------------------------#
# Modified by Martinski W. [2026-Sep-12] #
#----------------------------------------#
## Main Menu ##
if [ $# -eq 0 ] || [ -z "$1" ]
then
	menuSelection="" ; cfgUpdated=false

	while true
	do
		banner
		ShowStatus

		printf "    ${GREENct}Main Menu${CLEARct}\n"
		printf "    =========\n\n"
		printf " ${GREENct}1${CLEARct}. Install/reinstall ${shScriptName}\n"
		printf " ${GREENct}2${CLEARct}. Uninstall ${shScriptName}\n"
		if CheckInstall
		then
			printf " ${GREENct}3${CLEARct}. Display $shScriptName configuration file\n"
			printf " ${GREENct}4${CLEARct}. Start/restart $shScriptName background process\n"
			printf " ${GREENct}5${CLEARct}. Stop $shScriptName background process\n"
			printf " ${GREENct}6${CLEARct}. Edit $shScriptName configuration file\n"
			printf " ${GREENct}7${CLEARct}. Update script to latest version\n"
			printf " ${GREENct}8${CLEARct}. Additional options\n"
		fi
		printf "\n ${GREENct}e${CLEARct}. Exit\n\n"
		printf " Enter selection: "
		read -r menuSelection

		case "$menuSelection" in
			1)
				$shScriptFile -install -force
				_StopBackgroundProcess_ -menu >/dev/null

			if CheckInstall
			then
				if [ -s "$savedConfig" ]
				then
					echo -ne "\t"
					if PromptYN "Restore saved config file ($savedConfig)? (y/n):"
					then
						echo -en "\n\tRestoring saved file..."
						cp -fp "$savedConfig" "$configFPath"
						echo -e "$cm"
					else
						echo -e "\n\tKeeping default file."
					fi
					rm -f "$savedConfig"
				fi
				printf "\nKnock.sh version ${GREENct}${REV}${CLEARct} was successfully installed!\n"

				if PromptYN "\nWould you like to edit the config file now ($configFPath)? (y/n):"
				then
					echo
					$shScriptFile -edit -nobanner
					if PromptYN "Are you ready to start processing knocks (start $shScriptName)? (y/n):"
					then
						echo
						$shScriptFile -start -menu
					else
						printf "\nWhen ready, please run start from main menu\n"
					fi
				else
					printf "\nPlease edit the configuration file from main menu\n\n"
					printf "Once updated, please run choose start from the main menu to begin processing port knocks\n"
				fi
			fi
				_PressAnyKey_
				exec "$shScriptFile"
				exit
				;;
			2)
				$shScriptFile -uninstall && exit 0
				_PressAnyKey_
				continue
				;;
			[Ee]) break;;
		esac

		if ! CheckInstall
		then
			_InvalidMenuOptionHandler_
			continue
		fi

		case "$menuSelection" in
			3)
				_MenuShowConfig_
				_PressAnyKey_
				;;
			4)
				_StartBackgroundProcess_ -menu
				_PressAnyKey_
				;;
			5)
				_StopBackgroundProcess_ -menu
				_PressAnyKey_
				;;
			6)
				EditPortKnockConfig -edit -nobanner
				if "$cfgUpdated"
				then
					if PromptYN "Are you ready to start processing knocks (start $shScriptName)? (y/n):"
					then
						echo
						_StartBackgroundProcess_ -menu
					else
						echo
						_StopBackgroundProcess_ -menu
					fi
				fi
				_PressAnyKey_
				;;
			7)
				if UpdateScript
				then
					_PressAnyKey_ "Press ANY key to restart ${shScriptName}..."
					clear
					exec "$shScriptFile"
					exit
				else
					_PressAnyKey_
				fi
				;;
			8) _AdditionalOptionsMenu_
				;;
			*) _InvalidMenuOptionHandler_
				;;
		esac
	done

	banner
	printf "\nThanks for using ${shScriptName}!\n\n"
	exit
fi

#-------------------------------------#
# Added by Martinski W. [2026-Aug-06] #
#-------------------------------------#
_CheckSkynetInstalled_()
{
	local skynetScript="${SCRIPTS_DIR}/firewall"

	if [ ! -s "$skynetScript" ] || [ ! -s "$firewallStart" ]
	then return 1
	fi
	if grep -qE "$skynetScript .* skynetloc=.*/skynet .*# Skynet" "$firewallStart"
	then return 0
	else return 1
	fi
}

#-------------------------------------#
# Added by Martinski W. [2026-Aug-06] #
#-------------------------------------#
_Check_dmesgKnockLogFileSize_()
{
	if [ ! -s "$dmesgKnockLogFILE" ]
	then return 0
	fi
	local numLines  msgLAST
	numLines="$(wc -l < "$dmesgKnockLogFILE")"

	if [ "$numLines" -gt "$dmesgKnockLinesMAX" ]
	then  #Keep 2 entries as previous context#
		msgLAST="$(tail -n2 "$dmesgKnockLogFILE")"
		echo "$msgLAST" > "$dmesgKnockLogFILE"
		echo 
	fi
}

#-------------------------------------#
# Added by Martinski W. [2026-Aug-06] #
#-------------------------------------#
_Read_dmesgToKnockLogFile_()
{
	local knockMSG  logMsg  waitUSleep
	local checkCount  sleepCount  LASTmsg

	if ! _ValidateMutexFLock_ "$1"
	then
		logMsg="**ERROR**: INVALID Mutex Lock Found."
		_LogMsg_ "$logMsg" "$pLogERROR" ; _LogKnock_ "$logMsg"
		return 1
	fi

	if _CheckSkynetInstalled_
	then
		checkCount=6
		waitUSleep=333000
		logMsg="Skynet add-on was found installed"
		_LogMsg_ "$logMsg" "$pLogWARNG" ; _LogKnock_ "$logMsg"
	else
		checkCount=2
		waitUSleep=1000000
	fi
	sleepCount=0

	if [ ! -s "$dmesgKnockLogFILE" ]
	then LASTmsg=""
	else LASTmsg="$(tail -n1 "$dmesgKnockLogFILE")"
	fi

	while true
	do
		knockMSG="$(dmesg | grep -E "^${shScriptName}[[:blank:]].* PROTO=" | tail -n1)"
		if [ -n "$knockMSG" ] && [ "$knockMSG" != "$LASTmsg" ]
		then
			echo "$knockMSG" >> "$dmesgKnockLogFILE"
			LASTmsg="$knockMSG"
		fi
		usleep "$waitUSleep"
		sleepCount="$((sleepCount + 1))"

		if [ "$((sleepCount % checkCount))" -eq 0 ]
		then
			sleepCount=0
			if [ -f "$knockLoopDaemonSEM" ]
			then
				logMsg="Exiting $shScriptName dmesg log daemon"
				_LogMsg_ "$logMsg" "$pLogWARNG" ; _LogKnock_ "$logMsg"
				break
			fi
            _Check_dmesgKnockLogFileSize_
		fi
	done

	return 0
}

#-------------------------------------#
# Added by Martinski W. [2026-Jun-06] #
#-------------------------------------#
_CheckKnockWaitTimer_()
{
    if [ $# -eq 0 ] || [ -z "$1" ] ; then return 1 ; fi
    if top -bn1 | grep -qE "[/]${knockWaitTimerName}_${1}.sh[ ]+"
    then return 0
    else return 1
    fi
}

_StopKnockWaitTimer_()
{
    if [ $# -eq 0 ] || [ -z "$1" ] ; then return 1 ; fi
    local waitPID
    waitPID="$(top -bn1 | grep -E "[/]${knockWaitTimerName}_${1}.sh[ ]+")"
    [ -z "$waitPID" ] && return 0
    waitPID="$(echo "$waitPID" | awk -F' ' '{print $1}')"
    kill -TERM "$waitPID" >/dev/null 2>&1
    return 0
}

_StartKnockWaitTimer_()
{
    if [ $# -lt 2 ] || [ -z "$1" ] || [ -z "$2" ]
    then return 1
    fi
    # Make sure ONLY ONE timer per Port Knock #
    _StopKnockWaitTimer_ "$1"
    "$scriptFilePath" -waitTimer "$@"
    return 0
}

#-------------------------------------#
# Added by Martinski W. [2026-Jun-06] #
#-------------------------------------#
_Create_KnockWaitTimer_BGScript_()
{
    cat << 'EOFT' > "$bgScript_FPath"
#!/bin/sh
#----------------------------------------------------
# Initiate a port-specific knock sleep wait timer.
#----------------------------------------------------
set -u

readonly scriptFileName="${0##*/}"
readonly scriptFNameTag="${scriptFileName%%.*}"
readonly logTagStr="${scriptFNameTag}_[$$]"
readonly logDateTime="%Y-%b-%d %I:%M:%S %p %Z"
readonly logFilePath="/tmp/var/tmp/${scriptFNameTag}.LOG"
readonly isDebugFlag=false

# Give priority to built-in binaries #
export PATH="/bin:/usr/bin:/sbin:/usr/sbin:$PATH"

_DoCleanUp_()
{
   rm -f "$logFilePath"
   rm -f "$0"
}

trap '_DoCleanUp_ ; exit 0' INT QUIT ABRT TERM

if [ $# -eq 0 ]
then
    logger -st "$logTagStr" -p 3 "**ERROR**: NO parameter. Exiting..."
    exit 1
fi

if ! echo "$1" | grep -qE '^[1-9][0-9]{0,2}$' || \
   [ "$1" -lt 5 ] || [ "$1" -gt 199 ]
then
    logger -st "$logTagStr" -p 3 "**ERROR**: INVALID wait seconds [$1]. Exiting..."
    exit 1
fi

trap '' HUP
echo "$$" > "$logFilePath"
echo "$(date +"$logDateTime")" >> "$logFilePath"
sleep "$1" & wait $!

_DoCleanUp_
exit 0

#EOF#
EOFT

   chmod a+x "$bgScript_FPath"
}

#-------------------------------------#
# Added by Martinski W. [2026-Jun-06] #
#-------------------------------------#
_Launch_KnockWaitTimer_BGScript_()
{
    if [ $# -eq 0 ] || [ -z "$1" ] || [ -z "$2" ] || \
       ! echo "$1" | grep -qE "^${portTAGregex}$" || \
       ! echo "$2" | grep -qE '^[1-9][0-9]{0,2}$'
    then return 1
    fi
    local bgScript_FName="${knockWaitTimerName}_${1}.sh"
    local bgScript_FPath="${TEMP_DIR}/$bgScript_FName"

    if [ -s "$bgScript_FPath" ] && [ -n "$(pidof "$bgScript_FName")" ]
    then
        _LogMsg_ "*WARNING*: Script [$bgScript_FName] is already running..." "$pLogWARNG"
        return 1
    fi

    _Create_KnockWaitTimer_BGScript_

    if [ ! -s "$bgScript_FPath" ] || [ ! -x "$bgScript_FPath" ]
    then
        _LogMsg_ "**ERROR**: Script [$bgScript_FPath] NOT found." "$pLogERROR"
        return 1
    fi

    "$bgScript_FPath" "$2" & taskPID=$!
    _LogMsg_ "INFO: Background script [$bgScript_FName] started. PID: [$taskPID]"

    return 0
}

#-------------------------------------#
# Added by Martinski W. [2026-Jun-06] #
#-------------------------------------#
if [ "$1" = "-waitTimer" ]
then
	shift
	_Launch_KnockWaitTimer_BGScript_ "$@"
	exit 0
fi

#Added option for update version display#
if [ "$1" = "-version" ]
then
	if [ ! -f "$developFlag" ]
	then
		echo -e "Knock version:\t$REV"
	else
		echo -e "Knock version:\t$REV ${MAGNTct}${developVer_TAG}${CLEARct}"
	fi
	exit 0
fi

if [ "$1" = "-status" ]
then
	banner
	ShowStatus
	exit
fi

if [ "$1" = "-config" ]
then
	_MenuShowConfig_
	exit 0
fi

#-------------------------------------#
# Added by Martinski W. [2026-Jun-09] #
#-------------------------------------#
if [ "$1" = "-daemon" ]
then
	if [ ! -s "$shScriptFile" ]
	then
		_LogMsg_ "**ERROR**: $shScriptName is NOT installed yet" "$pLogERROR"
		exit 1
	fi
	if [ ! -s "$configFPath" ]
	then
		_LogMsg_ "**ERROR**: Missing configuration file [$configFPath]" "$pLogERROR"
		exit 1
	fi

	logMsg="Starting $shScriptName background process"
	_LogMsg_ "$logMsg" "$pLogWARNG" NOECHO ; _LogKnock_ "$logMsg"

	#Stop any current rogue background process#
	_CheckAndStopBackground_ScreenProcess_
	_CheckAndStopBackground_DaemonProcess_

	printf "Waiting for background process. Please wait...\n"
	_StartBackground_DaemonProcess_ 5

	_WaitForCustomFirewallRules_ 5
	CheckStatus && exit 0 || exit 1
fi

#----------------------------------------#
# Modified by Martinski W. [2026-Jun-09] #
#----------------------------------------#
#------------------------------------------------------#
# The Entware 'screen' utility is NO LONGER SUPPORTED.
# Inform users here if they still continue to use it.
#------------------------------------------------------#
if [ "$1" = "-screen" ]
then
	[ ! -x /opt/sbin/screen ] && exit 1
	#Stop any possible rogue 'screen' process#
	_CheckAndStopBackground_ScreenProcess_
	_LogMsg_ "**ERROR**: The Entware 'screen' utility is NO longer supported" "$pLogERROR"
	exit 1
fi

#----------------------------------------#
# Modified by Martinski W. [2026-Jun-06] #
#----------------------------------------#
if [ "$1" = "-firewall" ]
then
	_CreateCustomFirewallRules_
	exit 0
fi

#-------------------------------------#
# Added by Martinski W. [2026-Jun-06] #
#-------------------------------------#
_SetUpServicesStart_()
{
	# Clean up post-mount #
	if [ -s "$usbPostMount" ] && \
	   grep -q "$shScriptFile" "$usbPostMount"
	then
		sed -i -e "\\~${shScriptFile}~d" "$usbPostMount"
	fi

	echo -ne "\tUpdating services-start file..."
	if [ ! -s "$servicesStart" ]
	then
		echo "#!/bin/sh" > "$servicesStart"
		echo >> "$servicesStart"
	fi
	sed -i -e "\\~${shScriptFile}~d" "$servicesStart"
	echo "(sleep 60 && $shScriptFile -daemon) &  #Added by $shScriptName#" >> "$servicesStart"
	chmod 755 "$servicesStart"
	printf "${cm}\n"
}

#-------------------------------------#
# Added by Martinski W. [2026-Jul-30] #
#-------------------------------------#
_CheckInstallationRequirements_()
{
	local reqsCheckOK=true

	# Check run location #
	if [ "$(dirname "$scriptFLink")" != "$SCRIPTS_DIR" ]
	then
		reqsCheckOK=false
		printf "\n${ERRORct}**ERROR**: This script must be run from ${GREENct}${SCRIPTS_DIR}${CLEARct}\n"
	fi

	if [ ! -d "$ADDONS_DIR" ] || \
	   ! nvram get rc_support | grep -qF 'am_addons'
	then
		reqsCheckOK=false
		printf "\n${ERRORct}**ERROR**: This script is designed for Asuswrt-Merlin firmware only${CLEARct}\n"
	fi

	if "$reqsCheckOK" && [ "$(nvram get jffs2_scripts)" -ne 1 ]
	then
		nvram set jffs2_scripts=1 ; nvram commit
		_LogMsg_ "Custom JFFS scripts NVRAM setting was enabled" "$pLogWARNG"
	fi

	"$reqsCheckOK" && return 0

	printf "\n${CRITLct}Requirements for $shScriptName not met, please see above for the reason(s)${CLEARct}\n"
	_PressAnyKey_
	return 1
}

#----------------------------------------#
# Modified by Martinski W. [2026-Jun-08] #
#----------------------------------------#
if [ "$1" = "-install" ]
then
	if [ $# -lt 2 ] || [ -z "$2" ]
	then
		banner
		if ! PromptYN "Proceed with installing ${shScriptName}? (y/n):"
		then
			if PromptYN "Proceed with deleting file ${shScriptName}? (y/n):"
			then
				rm -f "$shScriptFile"
			fi
			printf "\nThanks for trying ${shScriptName}!\n"
			exit 0
		fi
		printf "\nInstalling ${shScriptName}...\n"
	fi

	if [ $# -gt 1 ] && [ "$2" = "-force" ] 
	then updateType='-force'
	else updateType='-check'
	fi

	if ! _CheckInstallationRequirements_
	then exit 1
	fi

	mkdir -p "$INSTALL_DIR"
	chmod 755 "$shScriptFile"
	echo

	# Set up configuration file #
	if [ ! -s "$configFPath" ]
	then
		echo -ne "\tCreating configuration file..."

		cat <<EOF > "$configFPath"
#$shScriptName Example configuration file

#Format Port Number <space> Interface(s) [comma separated] <space> Command to execute [to end of line]

#Wake up PC if 44444 knock comes from main lan, tailscale (lo), or wireguard server (wgs1)
44444 br0,lo,wgs1 ether-wake -i br0 xx:xx:xx:xx:xx:xx

#Reboot router if 44445 knock comes from main lan, tailscale (lo), or wireguard server (wgs1)
44445 br0,lo,wgs1 reboot

#Turn on VPN client
44446 br0 /jffs/scripts/enable-wireguard-rule.sh

#Turn off vpn client
44447 br0 /jffs/scripts/disable-wireguard-rule.sh

#Sensitive command. Only execute command after a knock from two different ports (15 seconds apart)
44449,44410 br0 /jffs/scripts/doubleKnock.sh

EOF
		printf "${cm}\n"

		if [ $# -lt 2 ] || [ -z "$2" ]
		then
			if [ -s "$savedConfig" ]
			then
				echo -ne "\t"
				if PromptYN "Restore saved config file ($savedConfig)? (y/n):"
				then
					echo -en "\n\tRestoring saved file..."
					cp -fp "$savedConfig" "$configFPath"
					echo -e "$cm"
				else
					echo -e "\n\tKeeping default file."
				fi
				rm -f "$savedConfig"
			fi
		fi
	else
		echo -ne "\tFound configuration file..."
		printf "${cm}\n"
	fi
	chmod 644 "$configFPath"

	_SetUpServicesStart_

	# Set up firewall-start #
	echo -ne "\tUpdating firewall-start file..."
	if [ ! -s "$firewallStart" ]
	then
		echo "#!/bin/sh" > "$firewallStart"
		echo >> "$firewallStart"
	fi
	sed -i -e "\\~${shScriptFile}~d" "$firewallStart"
	echo "$shScriptFile -firewall  #Added by $shScriptName#" >> "$firewallStart"
	chmod 755 "$firewallStart"
	printf "${cm}\n"

	# Set up profile.add #
	echo -ne "\tUpdating profile.add file..."
	if [ ! -s "$profileAdd" ]
	then
		touch "$profileAdd"
	fi
	sed -i -e "\\~${shScriptFile}~d" "$profileAdd"
	#Allow parameters
	echo "alias knock=\"sh $shScriptFile \$@\"  #Added by $shScriptName#" >> "$profileAdd"
	chmod 644 "$profileAdd"
	printf "${cm}\n"

	_CheckCustomSendEmailScript_ "$updateType"

	if [ $# -lt 2 ] || [ -z "$2" ]
	then
		printf "\nKnock.sh version ${GREENct}${REV}${CLEARct} was successfully installed!\n"

		if PromptYN "\nWould you like to edit the config file now [$configFPath]? (y/n):"
		then
			echo
			$shScriptFile -edit -nobanner
			if PromptYN "Are you ready to start processing port knocks (start $shScriptName)? (y/n):"
			then
				echo
				$shScriptFile -start
			else
				echo -e "\nWhen ready, please run 'knock -start'"
			fi
		else
			echo -e "\nPlease update the configuration file from the default ('knock -edit')"
			echo
			echo "Once updated, please run 'knock -start' to begin processing port knocks"
		fi
	fi
	exit 0
fi

#----------------------------------------#
# Modified by Martinski W. [2026-May-31] #
#----------------------------------------#
if [ "$1" = "-start" ] || [ "$1" = "-restart" ]
then
	theArg=""
	[ $# -gt 1 ] && theArg="$2"
	_StartBackgroundProcess_ "$theArg"
	exit $?
fi

#----------------------------------------#
# Modified by Martinski W. [2026-May-31] #
#----------------------------------------#
if [ "$1" = "-stop" ]
then
	theArg=""
	[ $# -gt 1 ] && theArg="$2"
	_StopBackgroundProcess_ "$theArg"
	exit $?
fi

#----------------------------------------#
# Modified by Martinski W. [2026-Jun-08] #
#----------------------------------------#
if [ "$1" = "-uninstall" ]
then
	banner
	if ! PromptYN "Proceed with uninstalling $shScriptName? (y/n):"
	then
		printf "\nUninstallation was canceled. Exiting...\n"
		exit 1
	fi
	printf "\nUninstalling ${shScriptName}...\n"

	_CheckAndStopBackground_ScreenProcess_ silent
	_CheckAndStopBackground_DaemonProcess_ silent

	if [ -s "$profileAdd" ] && \
	   grep -q "/$shScriptName" "$profileAdd"
	then
		sed -i -e "\\~/${shScriptName}~d" "$profileAdd"
	fi
	if [ -s "$usbPostMount" ] && \
	   grep -q "/$shScriptName" "$usbPostMount"
	then
		sed -i -e "\\~/${shScriptName}~d" "$usbPostMount"
	fi
	if [ -s "$servicesStart" ] && \
	   grep -q "/$shScriptName" "$servicesStart"
	then
		sed -i -e "\\~/${shScriptName}~d" "$servicesStart"
	fi
	if [ -s "$firewallStart" ] && \
	   grep -q "/$shScriptName" "$firewallStart"
	then
		sed -i -e "\\~/${shScriptName}~d" "$firewallStart"
	fi

	rm -f "$versionFPath"
	rm -f "$developFlag"
	[ -s "$configFPath" ] && \
	cp -fp "$configFPath" "$savedConfig"
	rm -f "$configFPath"
	rm -f "$optConfFile"
	rm -f "$shScriptFile"
	rm -f "$logKnockFPath"
	rm -f "$dmesgKnockLogFILE"

	#Attempt to remove installation directory#
	if [ "$(pwd)" = "$INSTALL_DIR" ]
	then
		echo "**ERROR**: cannot remove install directory $INSTALL_DIR"
	else
		rmdir "$INSTALL_DIR" 2>/dev/null
	fi

	#Clean up and reset Firewall#
	_RemoveCustomFirewallRules_ ALL
	service restart_firewall >/dev/null

	printf "\nKnock.sh is uninstalled\n"
	[ -s "$savedConfig" ] && \
	echo "Existing configuration file saved as $savedConfig"
	echo "Thanks for using ${shScriptName}!"
	exit 0
fi

#Make install of 'develop' version easier#
if [ "$1" = "-develop" ]
then
	if [ -d "$INSTALL_DIR" ]
	then
		touch "$developFlag"
		UpdateScript -force
		exit 0
	fi

	if ! _CheckInstallationRequirements_
	then exit 1
	fi

	mkdir -p "$INSTALL_DIR"
	touch "$developFlag"
	chmod 755 "$shScriptFile"
	exec "$shScriptFile"
	exit 0
fi

if [ "$1" = "-main" ] || [ "$1" = "-stable" ]
then
	rm -f "$developFlag" 2>/dev/null
	UpdateScript -force
	exit 0
fi

#----------------------------------------#
# Modified by Martinski W. [2026-May-31] #
#----------------------------------------#
if [ "$1" = "amtmupdate" ]
then
	if [ $# -gt 1 ] && [ "$2" = "check" ]
	then
		exit 0
	fi

	if [ -f "$developFlag" ]
	then
		gitURL_REPO="$SCRIPT_URL_DEVL"
	fi
	echo -n "Running amtmupdate..."
	rm -f "$versionFPath"

	if ! _DownloadFileFromRepo_ "$gitURL_REPO" "$versionFName" "$versionFPath"
	then
		printf "\nThe file ${REDct}${versionFName}${CLEARct} failed to download.\n"
		exit 1
	fi
#	if ! _DownloadFileFromRepo_ "$gitURL_REPO" "$shScriptName" "$shScriptFile"
	if ! _DownloadFileFromRepo_ "$gitURL_REPO" "$shScriptName" "$shScriptFileUnverified"
	then
		printf "\nThe script ${REDct}${shScriptName}${CLEARct} was NOT updated. Download failed.\n"
		exit 1
	fi

	#Are we on develop banch (delete check once on stable banch code is signed)
	if [ -f "$developFlag" ]
	then
			if _VerifySignature_ "$shScriptFileUnverified" silent
			then
			printf "Verify Status: ${GREENct}Valid Signature${CLEARct}\n"
			else
				printf "Verify Status: ${REDct}BAD OR MISSING SIGNATURE!${CLEARct}\n"
				printf "The script ${REDct}${shScriptName}${CLEARct} was NOT updated. Download failed.\n"
				return 1
			fi
			printf "Proceeding with install..."
	else
		printf "Verify Status: ${REDct}BYPASSED${CLEARct}\n"
		printf "Proceeding with install..."
	fi

	#Verification complete, continue with install
	cp "$shScriptFileUnverified" "$shScriptFile"

	chmod 755 "$shScriptFile"
	$shScriptFile -install -force >/dev/null
	$shScriptFile -start -nobanner >/dev/null
	printf "${cm}\n"
	echo "amtmupdate completed."
	exit 0
fi

if [ "$1" = "-update" ]
then
	UpdateScript
	exit
fi

if [ "$1" = "-edit" ]
then
	theArg=""
	[ $# -gt 1 ] && theArg="$2"
	EditPortKnockConfig "-edit" "$theArg"
	exit
fi

if [ "$1" = "-email" ]
then
    if ! "$email_ENABLEDopt"
	then return 1
	fi
	shift ; _SendKnockEmail_ "$@"
	exit $?
fi

#-------------------------------------#
# Added by Martinski W. [2026-Aug-06] #
#-------------------------------------#
if [ "$1" = "-dmesgLog" ]
then
	if [ $# -lt 2 ] || [ -z "$2" ] || \
	   ! echo "$2" | grep -qE '^[0-9]+$'
	then
		logMsg="**ERROR**: No parameter for 'dmesgLog' process"
		_LogMsg_ "$logMsg" "$pLogERROR" ; _LogKnock_ "$logMsg"
		exit 1
	fi
	trap '' HUP
	_Read_dmesgToKnockLogFile_ "$2"
	exit $?
fi

if [ "$1" = "-verify" ]
then
	if [ $# -lt 2 ] || [ -z "$2" ]
	then
		file=$0
	else
		file=$2
	fi

	#See if public key was supplied from command line
	if [ $# -gt 2 ]; then
		if [ "$3" == "leg" ]; then
			echo "Verifying legacy signature of file: $file"
			echo
			_VerifySignature_ $file "$3"
		elif [ -f "$3" ]; then
			echo "Verifying signature of file \"$file\" with public key \"$3\""
			echo
			_VerifySignature_ $file "$3"
		else
			echo "Error: public key $3 not found"
			exit 1
		fi
	else
		echo "Verifying signature of file: $file"
		echo
		_VerifySignature_ $file
	fi
	exit $?
fi


if [ "$1" != "-loop" ]
then
	printf "\nKnock.sh: Router Commands for non-admin users\n"
	printf "Version: ${GREENct}$versionStr_TAG ${MAGNTct}${branchxStr_TAG:-[Branch: production]}${CLEARct}\n"
	echo
	echo "To install:"
	echo -e "\t1) Move script to ${SCRIPTS_DIR}/ directory"
	echo "	2) Run 'sh" $shScriptFile "-install'"
	echo "	3) Follow install prompts to edit config and start knock background process -or-"
	echo "	3B) Manually update $pKnockConfig configuration file in the ${INSTALL_DIR}/ folder"
	echo "		Format of file is:"
	echo "		Port Number <space> Interface(s) [comma separated] <space> Command to execute [to end of line]"
	echo -e "\t\tDefault configuration file has use-case examples:"
	echo -e "\t\t\tWake PC, reboot router, and run custom enable/disable scripts (e.g. for VPN Director rules)"
	echo "	4B) Run 'knock -start'"
	echo
	echo "To update configuration:"
	echo "	Run 'knock -stop'"
	echo "	Run 'knock -edit' -or-"
	echo "	Manually update $configFPath"
	echo "	Run 'knock -start'"
	echo
	echo "To display current Knock status:"
	echo "	Run 'knock -status'"
	echo
	echo "To display current configuration file information:"
	echo "	Run 'knock -config'"
	echo
	echo "To update to the lastest version of script:"
	echo "	Run 'knock -update'"
	echo
	echo "To uninstall:"
	echo "	Run 'knock -uninstall'"
	echo
	echo "To display main menu:"
	echo "	Run 'knock'"
	exit 0
fi

#----------------------------------------#
# Modified by Martinski W. [2026-Aug-06] #
#----------------------------------------#
Read_dmesgDATA()
{
	local IFACE  SRCIP  MSGID  DPORT  PROTO  knockMSG  tempMSG

	knockMSG="$(grep -E "^${shScriptName}[[:blank:]]+" "$dmesgKnockLogFILE" | tail -n1)"
	if [ -z "$knockMSG" ] ; then echo ; return 1 ; fi
	tempMSG="$(echo "$knockMSG" | awk -v RS=' ' '{print}')"

	IFACE="$(echo "$tempMSG" | grep '^IN=')"
	SRCIP="$(echo "$tempMSG" | grep '^SRC=')"
	MSGID="$(echo "$tempMSG" | grep '^ID=')"
	DPORT="$(echo "$tempMSG" | grep '^DPT=')"
	PROTO="$(echo "$tempMSG" | grep '^PROTO=')"

	if [ -n "${DPORT:+xSETx}" ]
	then  #Port Knock "signatures"#
		prevKnockSIG="$nextKnockSIG"
		nextKnockSIG="$DPORT $IFACE $SRCIP $PROTO"
	fi
	msgDATA="${MSGID:-ID=99999} ${DPORT:-DPT=0} $IFACE $SRCIP $PROTO"
}

#----------------------------------------#
# Modified by Martinski W. [2026-May-31] #
#----------------------------------------#
Read_dmesgID()
{
	local dmesgID
	if [ -z "$msgDATA" ] ; then echo ; return 1 ; fi
	dmesgID="$(echo "$msgDATA" | awk -F' ' '{print $1}' | awk -F '=' '{print $2}')"

	if [ "$dmesgID" -eq 0 ] && [ $# -gt 0 ] && [ "$1" = "checkID" ]
	then
		#To handle ID field from iOS always being ZERO#
		dmesgID="$FAKE_NUMID"
		echo "$FAKE_KMESG" >/dev/kmsg
		"$isDEBUG" && \
		printf "ID is ZERO. Adding fake kernel ring buffer message.\n"
	fi
	echo "$dmesgID"
}

#-------------------------------------#
# Added by Martinski W. [2026-Jun-07] #
#-------------------------------------#
_WaitAndCheckForSemaphore_()
{
    local retCode=1  sleepSECS
    local sleepSecsNUM=0  sleepSecsMAX=2

    if [ $# -gt 0 ] && [ -n "$1" ] && \
       echo "$1" | grep -qE '^[1-9][0-9]?$'
    then sleepSecsMAX="$1"
    fi

    while [ "$sleepSecsNUM" -lt "$sleepSecsMAX" ]
    do
        if [ "$sleepSecsNUM" -eq 0 ]
        then sleepSECS=2
        else sleepSECS="$((sleepSecsMAX - 2))"
        fi
        sleep "$sleepSECS"
        if [ -f "$knockLoopDaemonSEM" ]
        then retCode=0 ; break
        fi
        sleepSecsNUM="$((sleepSecsNUM + sleepSECS))"
    done
    return "$retCode"
}

fullPortLIST="" ; dupPortLIST=""
if ! _CheckConfigurationFile_
then exit 1
fi

#---------------------------------------------------#
# Make sure ONLY ONE background process is running.
#---------------------------------------------------#
if ! _AcquireMutexFLock_
then exit 1
fi

trap '' HUP
rm -f "$knockLoopDaemonSEM"

if [ ! -f "$dmesgKnockLogFILE" ]
then printf '' > "$dmesgKnockLogFILE"
fi

nohup "$shScriptFile" -dmesgLog "$$" >/dev/null &
sleep 1  #Give some time for 2nd daemon to start#

isDEBUG=false
portNumOK=false
thePortNum=""
srceIPaddr=""
portListCount=0
sleepINTERVAL=3

knockWaitNUM=0
knockWaitMAX=60
prevKnockSIG="N/A"
nextKnockSIG="N/A"

nextID="N/A"
msgDATA=""

Read_dmesgDATA
prevID="$(Read_dmesgID checkID)"

echo "Knock.sh started"
echo "Version $REV"

# For Debug Logging of Port Knocks #
logKnockEnabled="$(_GetConfigOption_ LOG_KNOCK_ENABLE false)"

logMsg="Waiting for port knocks [v${versionStr_TAG}]..."
_LogMsg_ "$logMsg" "$pLogWARNG" ; _LogKnock_ "$logMsg"

renice 10 $$

#----------------------------------------#
# Modified by Martinski W. [2026-Jul-30] #
#----------------------------------------#
while true
do
    #For Quicker Response#
    if _WaitAndCheckForSemaphore_ "$sleepINTERVAL"
    then break
    fi
    knockWaitNUM="$((knockWaitNUM + sleepINTERVAL))"

    Read_dmesgDATA
    nextID="$(Read_dmesgID)"

    #---------------------------------------------------------#
    # Do *NOT* accept the same Port Knock within ONE minute
    # to prevent executing the same command within just secs 
    # in case a user accidentally triggers the same event.
    # But allow/accept a different Port Knock after ~8 secs.
    # This allows for faster handling of Multi-Port Knocks.
    #---------------------------------------------------------#
    if [ -z "$nextID" ] || \
       { [ "$nextID" -ne 0 ] && [ "$prevID" = "$nextID" ]
       } || \
       { [ "$prevKnockSIG" = "$nextKnockSIG" ] && \
         [ "$knockWaitNUM" -lt "$knockWaitMAX" ]
       }
    then continue
    fi

    knockWaitNUM=0  #Reset for next Port Knock#
    kPORTx="$(echo "$msgDATA" | awk -F' ' '{print $2}' | awk -F '=' '{print $2}')"
    kIFACE="$(echo "$msgDATA" | awk -F' ' '{print $3}' | awk -F '=' '{print $2}')"
    kSRCIP="$(echo "$msgDATA" | awk -F' ' '{print $4}' | awk -F '=' '{print $2}')"
    kPROTO="$(echo "$msgDATA" | awk -F' ' '{print $5}' | awk -F '=' '{print $2}')"

    logMsg="Knock detected on interface [$kIFACE] into port [${kPORTx}:${kPROTO}] with ID=[$nextID] from SRC=[$kSRCIP]"
    _LogMsg_ "$logMsg" "$pLogWARNG" ; _LogKnock_ "$logMsg"

    exitConfigLoop=false
    while read -r cfgLINE
    do
        if [ -z "$cfgLINE" ] || \
           echo "$cfgLINE" | grep -qE '^[[:blank:]]*[#].*'
        then continue  #SKIP#
        fi
        cfgLINE="$(echo "$cfgLINE" | sed 's/  \+/  /')"
        thePORTx="$(echo "$cfgLINE" | awk -F' ' '{print $1}')"
        theIFACE="$(echo "$cfgLINE" | awk -F' ' '{print $2}')"
        theCMDx="$(echo "$cfgLINE" | awk -F' ' '{match($0, $3); print substr($0, RSTART)}')"

        if [ -z "$thePORTx" ] || [ -z "$theIFACE" ] || [ -z "$theCMDx" ] || \
           echo "$theCMDx" | grep -qE '^[[:blank:]]*[#].*'
        then continue  #INVALID#
        fi

        thePORTx="$(_NormalizeCSVList_ "$thePORTx")"
        theIFACE="$(_NormalizeCSVList_ "$theIFACE")"
        portIFacesLst="$(echo "$theIFACE" | tr ',' ' ')"
        portNumSeqLst="$(echo "$thePORTx" | tr ',' ' ')"
        portListCount="$(echo "$thePORTx" | awk -F',' '{print NF}')"
        tempNumSeqLst="" ; activeIFaceOK=true ; portNumOK=true

        for pIFace in $portIFacesLst
        do
            if ! _CheckInterface_ "$pIFace" NOLOG
            then activeIFaceOK=false
            elif [ "$pIFace" = "$kIFACE" ]
            then activeIFaceOK=true ; break
            fi
        done

        for pNumber in $portNumSeqLst
        do
            if ! _ValidatePortNumber_ "$pNumber" NOLOG
            then portNumOK=false
            fi
            if _CheckDupPortFound_ "$pNumber" NOLOG 
            then portNumOK=false
            fi
            taggedPort="$(_GetTaggedPortNumber_ "$pNumber")"
            tempNumSeqLst="${tempNumSeqLst:+$tempNumSeqLst }$taggedPort"
        done
        portNumSeqLst="$tempNumSeqLst"

        if [ "$portListCount" -gt "$MULTI_PORT_KNOCK_MAX" ]
        then
            portNumOK=false
            logMsg="**ERROR**: INVALID number of ports [$thePORTx] found"
            _LogMsg_ "$logMsg" "$pLogERROR" NOLOG ; _LogKnock_ "$logMsg"
        fi

        if [ "$portNumOK" = "false" ] || \
           [ "$activeIFaceOK" = "false" ]
        then
            logMsg="*WARNING*: The port knock entry [$cfgLINE] will be ignored"
            _LogMsg_ "$logMsg" "$pLogWARNG" NOLOG ; _LogKnock_ "$logMsg"
            echo
            continue
        fi

        if ! echo "$portIFacesLst" | grep -qw "\b${kIFACE}\b" || \
           ! echo "$portNumSeqLst" | grep -qw "\b${kPORTx}_${kPROTO}\b"
        then continue  #NO MATCH#
        fi

        if [ "$portListCount" -eq 1 ]
        then
            thePortNum="$portNumSeqLst"
        else
            thePortNum=""
            exitConfigLoop=false
            thisNum=0 ; prevNum=0 ; nextNum=0
            thisPortNum="N/A" ; prevPortNum="" ; nextPortNum=""

            while [ "$((++thisNum))" -le "$portListCount" ]
            do
                if [ "$thisNum" -eq 1 ]
                then
                    prevNum=0
                    prevPortNum=""
                    srceIPaddr="$kSRCIP"
                else
                    prevNum="$((thisNum - 1))"
                    prevPortNum="$(echo "$portNumSeqLst" | awk -v fn="$prevNum" -F' ' '{print $fn}')"
                fi
                if [ "$thisNum" -ge "$portListCount" ]
                then
                    nextNum=0
                    nextPortNum=""
                else
                    nextNum="$((thisNum + 1))"
                    nextPortNum="$(echo "$portNumSeqLst" | awk -v fn="$nextNum" -F' ' '{print $fn}')"
                fi
                thisPortNum="$(echo "$portNumSeqLst" | awk -v fn="$thisNum" -F' ' '{print $fn}')"

                if [ "$kSRCIP" != "$srceIPaddr" ] || \
                   [ "${kPORTx}_${kPROTO}" != "$thisPortNum" ]
                then continue  #NO Match#
                fi

                if [ -n "$nextPortNum" ] && \
                   { [ -z "$prevPortNum" ] || \
                     _CheckKnockWaitTimer_ "$prevPortNum" ; }
                then
                    if [ -n "$prevPortNum" ] && \
                       _CheckKnockWaitTimer_ "$prevPortNum"
                    then
                        logMsg="Port [${prevPortNum//_/:}] timer running"
                        _LogMsg_ "$logMsg" ; _LogKnock_ "$logMsg"
                        _StopKnockWaitTimer_ "$prevPortNum"
                    fi
                    logMsg="Starting port [${thisPortNum//_/:}] timer"
                    _LogMsg_ "$logMsg" ; _LogKnock_ "$logMsg"
                    _StartKnockWaitTimer_ "$thisPortNum" "$MULTI_PORT_KNOCK_WAIT"
                    exitConfigLoop=true
                    break  #Get Next Port in the sequence#
                fi

                if [ -z "$nextPortNum" ] && \
                   [ -n "$prevPortNum" ] && \
                   _CheckKnockWaitTimer_ "$prevPortNum"
                then
                    logMsg="Port [${prevPortNum//_/:}] timer running"
                    _LogMsg_ "$logMsg" ; _LogKnock_ "$logMsg"
                    _StopKnockWaitTimer_ "$prevPortNum"
                    thePortNum="$thisPortNum"
                    break  #Got Complete Port Sequence#
                fi
            done

            "$exitConfigLoop" && break
        fi

        if [ -n "$thePortNum" ] && [ "${kPORTx}_${kPROTO}" = "$thePortNum" ]
        then
            logMsg="Executing CMD=[$theCMDx] PORT=[$thePORTx] IF=[$kIFACE] SRC=[$kSRCIP]"
            _LogMsg_ "$logMsg" "$pLogWARNG" ; _LogKnock_ "$logMsg"
            # If calling a script pass relevant port knock info #
            if ! echo "$theCMDx" | grep -qE "($SCRIPTS_DIR|$INSTALL_DIR)/.+"
            then eval $theCMDx &
            else eval $theCMDx "$kIFACE" "$kSRCIP" "$thePORTx" &
            fi
            # Email Notification #
            $shScriptFile -email "$kIFACE" "$kSRCIP" "$thePORTx" "$theCMDx" &
            thePortNum="" ; srceIPaddr=""
            break  #Get Next Port Knock#
        fi
    done < "$configFPath"

    if _WaitAndCheckForSemaphore_ "$sleepINTERVAL"
    then break
    fi
    knockWaitNUM="$((knockWaitNUM + sleepINTERVAL))"

    # Get retry entry #
    Read_dmesgDATA
    prevID="$(Read_dmesgID)"

    if [ "$prevKnockSIG" != "$nextKnockSIG" ]
    then  #Reset for new port knock#
        prevID="$nextID"
        nextKnockSIG="$prevKnockSIG"
    else
        prevID="$(Read_dmesgID checkID)"
    fi
done

renice 0 $$
_ReleaseMutexFLock_

exit 0

#EOF#
#Signed Sun Dec 27 16:25:48 UTC 2026
#-----BEGIN LEGACY SIGNATURE-----
#MGUCMQDdF8CaYn4MKrig/Ro6E2dr9u2SH3U1nL86chrxSsyjsjpN0AI8qxMUchmO
#RbGsU3wCMAdO0ijL3eQb5Pa/hRqWcdPDVpzIKfSKCeFcRdlgY+ghSEkMcgV6zDxr
#A6KEB10ABg==
#-----END LEGACY SIGNATURE-----
#Signed Sun Dec 27 16:26:07 UTC 2026
#-----BEGIN SIGNATURE-----
#S9TZxi2JZOPqhu4Ftq5uNTgw65QNBGLDJrghX/y8amk4l7Lhe8hPg6XTq/k1m0Dn
#K115ViF/FrpCBpZiffM7CSuUrVpBSXcMwNp4mfBN6TpJWh5I9C0EdMCdZ/7BI87v
#18d4Gnr1v0L/v7jwFsb0heCukvipFBFNhau0tyhX3z+sYFKBXi0ABbijX4c8rTR/
#jaRGf6y7OJZzXR/prghmbWikPEOJFdjbdwp/B3w2f/kqXkBPTG6J3EyANl7gZByN
#Xhm77RNodbC2BVEf5az5MOnOd/3pmQXSY1GMvii9cvV/ahbwXUIHNaAgN8FvcLN6
#dA2zPIBVd+dceKQzD4WLCwJrjqZrwr5lHZJjtYQxzN0f44YE/lNCM/UUDzezmwxa
#GemVTbtCRIbpgVV13Hiqe+KthXoIoPn1MozyfkDCPfYXG43ddm1ThwlsL9GL0yEd
#YA96OF4pIZGsmc4y+q6XRwoEWqwN2zIBgNm0gtPMXL5xhz9ywAtyJvgebv2yt2fN
#as/PsMAZIFWhPs+s9UQlSb+3oq4D11r3mr7tBdREXMwHbAxLFCHRBDRUS714rgez
#PnOzUZQ2HCtcCWDSfuFSnQ+oB6BXFCxzMxd2wCBMh+mt5JAbFV7xQ4LDA7+pttj0
#oXnDLuD6lsEMl2JJzH7XExx73m9RchCZQYNZLKPtignC0J/yj+CqtQBvbS/OLHNM
#KvUDCh4sIoNYTlVUphTHqLk1zUOHly4D9LdUuJ9FAzx+tx9WAN7bq1f/7nCWCH9o
#ZAwNMCSBw56Bppv4HU3LknXiENVP8bPLLP2xw/6FYPyC8+F50+EDpx5oJH9MVCUF
#XUtvvZCIoEYAxWsPT1NcFFyujnx910AYb+99y45wPziCp+I8Fx5R2Pvulo2HcZn2
#zwQDCzQVw5W3bGBQR8JQ1mXVCZOnnZZOiSCclzHyA7yfHEmwODHsstKOh3DkH7E4
#8zmF79/mfKM9ulMut9SUGJ4uzyDSYvNJDkWb0AtHSAu7ErgkXBu3qxcZU50XIoxc
#3fRWylMOG+EpJGjIDeVCy8//FPOiP9bQMZ9iGKKR/x0VN3W6EiVmw1dc7c634Gzh
#OCAPXHpUHWTmIYRyhAG1aJKTQVN/6tjVbl/h6Es3MyqIm4vYvRz2RJYpt/sIAGGw
#C9BGcWNKuPVwo2xDgL1uN6KuSvDvrnOEDfGMkxreAA71nY3wFm+sbaXW+X7tr85d
#/xV5enHmDWmctYxpVNIF2+Dg6yo0JOwAoMdCVsWFdeLhr6LgHeSQM3JH/ci8MmKi
#P/FLORq6wdhfXStTMjcnzlwzdr8oXujIR1HBNUlw9gH/xu8KzgkJ9QmsaY5SS1Bk
#JfrXu+FdOdsS25EQC2FDWtCZiesT07KiIfinSa6Ff61jdShx+Ayn+282sznUlUqV
#KawHYFbwSGcvjYFjJvWm8sLsFbPpaNbKLALJJzKRXvSO6DEgSs526X/vhOFAzDiU
#x2I5B5ZISwC9Qij86mqlrbrFbprtAnDuup1icxaAGgYegf9xa5lT5/wdsTypAkSh
#mU0dk5H5W50+nMDWZk3VPr6mENe5p9Ft0yJOuhg2QQwET+uaV2WggIDLraGSw9Xk
#/mV4Oy5zfPwTETUN6jpryfX5MGUsRRzSVhFGL9dkcccO6KuebtbHbMoJrI4G/Fmt
#kVkXGhtEOEWJozRbCt+NJD6/eQZMkYP/7T8CJnWTd1R2j3sA9Qpe6je9JLOVJFag
#aS9frBrqg8kDj/VSulh9IGQC+tHQQFuCtNcB3KdHa5XCXakjr2eVS7nvfkmbor4L
#ukk8R/TOdJb2dWB1ATGL2YnNojgCr4mbdFAO9Jnif/fKrZSvFwfFWYVehDigRg5N
#IIarLSfmEVSQUJ+un8ymPkg4wsBxV+mgmvDIxPHgWlwrNJ0JZZouC/c8mKaY5qJA
#Xnr09trSEfE5IamDs3pu2PjD31hVRB6fhRx+O2iJTRsOyGje+59pIWyVISl4yBNz
#3qS9KWrLkrYTAk+tRRCqRD0RR0h02sCNcskiVcu2fcC9alqy0nl1G7AeM4uJ3pbu
#18ydxcL25p8EXMPzKq+5nlF1zXk+gaciAt6ME1BUAw5sU/jzn9VlXIB62vlhVeXI
#cXaS7ExAL6ojlj3I9hbrpsAyIExahN3H2GjsX0IFUmn8vyxO+0Mo3MRq9T7MzIrK
#W7AcPMrYJmnb77dJflZPbtRZ0Mcr9jQ0ShlaZx3/+A9Zi5PF5ueVFdxlkO+6YNiL
#/s+/7+8LU+aEoLqAb7whKlKSe3Ou7SLMt7ft9pwy+3vmxJXSgiRHd9SFd+ili3Kq
#2V42LQrphA4y5ZjLimlge0rZPeir8a9JxuvZ59E+JX+yUDHWhv0kMlfoJvfRrOub
#y5n7TLPTK8mGPeOJhBR8jFjY+HgwkY0KbFLLy46Hl9LNz9KhtnSLWdpt42Uz9G8t
#CI7nihiELxZw0Jq45q9OPCiOkTj7QH615ogB+zHiv06sevjr4t9F2TRf9X6Dddzo
#AuGvLLCkpEXVsxe8WcF2TDdlggpXeIDswxZrqdqWsQh9a4RiKsp+GbPJ0dN7MK1X
#pIhUn9gwRteTMKXucewyM9bTW1fOXA88L14nh0yR7pxTDiYFhbcM6JKqgFa9FiRE
#2ShU/PxHRpe6ZkYjq+659OqzjijiHu8cvfbXDkVDW7kYYiry7nJyVVg71CDi4zx6
#NuVj2zyYw1hiYxKAkXDw/kPmC4DImOGdZahJ3TY/VAveK6R5we7f5eLBBaxxShwF
#OGl8Y7JAmpnyrL1h5nQj4o37LaiGtDGxCiBKCfJlM86t9HarKjBa3nE9rWl2VMeQ
#w8likyhAQ7pn52uoA4TzogPRmwRHY6dXQKdqwDTj5k5O0EXiX9ISjBD6k+FrXEmL
#zyaCk8t5WyiJllBqngGyMYE/5PRotvV+NYVN3m+TIPAQZJUiVLN052Hn2hHqk7al
#E4QhuGhAlyMgufvERv4Y5uXdRkIxhe8JUYMJm27IB1V6/aKQE74q7POFw5GStQCr
#Zn3cqsVmQgyjI1eSXynOD+SJxnnTSflgg7q5+rxO8FeVkvStcnLBGxmLhz51IobP
#xLqN86/sC4Hciyx3Gz0jpb3ENwZoKwkM94XC4lZjA6RdqMFPPMRgvpUo3gSVDi5R
#8jYPZtU7dvnEVyqmno3ZZu0POcpGD8OWhbqZkTLD69moeEbUHiP2/2kfvWgyJUT3
#9nR/IfgfPLIKjNezSSua70NFqFVfar6IEB6rPxLNHCQLGUIP2ktZ5fROvQnzNcmF
#9eNns3yWfdntozvxpFgmAkCXo8P4H0UX70eIufexpUpE2DqDhWP0/GtfvQUCT96A
#JKwvvIqpBVZMcB4JjLkW6w21crVpWCPaTN3UzXHI+yzO3SW5SwkKMoYUQxGEiw1Q
#dZ+m0bsoqtnVYblhkuD/NTUq/sh7UCINS2PH7XrZsrWme3v2sSaF+tjNhc1Wv9E9
#yzFw/bvt9RQrjT8FyCBaxewdo7bmm1BbcKdeRglKMnXm8YonAfujh5Iwwr6Uebj1
#IquHKdVyyNkQzqYR7oLh98bohlKRUwhlrkie45fbHGy34xpYY1WGUndgOp45a+RV
#PZzsqEu3eZmMKMB2ODONFQGkcpyir175/9ZGhqC51+Rf4kGxaFk+4IMZqPJHb0wJ
#MJ8B96+honcOLsEU2XqLGLVnfnCLe8ic+OgvePuMET+1PF3HRGYa2jmwhJgWkgJa
#vbkkTpweuk4CMgs1f584VRIMeoLNe5ODPNsfIqA5fSR+LkNeSAKjsCApKoYUFiUA
#SfkNEQjylZ1q7GNtI5PgmCSOOcNgSjC3bhAGwLck3jbnmr7rQdqSVhO5STd0GFsE
#yJpE/GLeC74S59wX1swA4ngCkmmxGTZwTZFeAlUjXHyfXtx8KVBSCPO5mEP3wxwM
#yoOB5c3563V56LllEYGl/T7pglTlavy2ceovW+ne0tafc+ZqZDFQR8eghq2LPlLZ
#4Tx11t3lO9Q9+19tgW9y3WL/dDYJ3u4i2pvDxu0wVQv6bWOrXMHRiOF6v2oNV1xA
#Co6P2nBlzmEsqlSUlKkFHzxk6CeKqk8tEPrGxTWAPU4NVoDXClGNhTyyAGbicbFH
#o/76ojLKBu3R5ghjJo19ORUSwbXIXaEfmyx9E4rcvHmKWRoirBMV2wKvTGfSkIzP
#rEkVGOxzI/91695T4h14OYIfrGEcBl3+03kjQ3D5ApqVk1/YXOWw0lQRBO29ZP10
#VJBNR+cpt0fRNg3dwTkTHG89nMrSDKAgXiS+VkG2NCYM48ZF1domSBgG5uttj/Uj
#bvAOHrFqEZ/h+A05QvMdI1mJQnfBnXB4n85YpAkUa96myGOAQ7+qSBDNCcf0KFBz
#PrJ9uDny+V0prkqXxHTeau/U03vK2HbbzoheEFS8yLH2fCdOBc2cepA4Sfx04JKE
#JCiQCGXRHDWydV0Ox/DX80F3ySxATy0COPuqTOVG3NoMU+4qH0OdgBvUusLeOgGW
#LDCthDFNIrxID3utk9Y+M/I1TvzYUdx07RYwdIy32W16W54LcI+Z4ozWdrZi4OcV
#gLSGCVwbRkKQnpYREBEu2PpdO8m673qD2B5DJuLNo1fZa4JIfNuIGRbfbuS7ZzRf
#s26YswDMBtvsYAfMBn5v3CrO/m0/we2ZTy1J4NZ3a9MkNaunkn/iDBOJJdBSEnih
#Q5dDJ/3XZWkw/Tt7okvp1jgtAzGf9pt3Go73xqYAOc36pLL0WVPe2Dsg3gmBvLrG
#hX6wfevAKCeNgzmWiUaVuCARqC8G7KGsgk3V5rMu+9MI1UP/5Br5ijGYlPLBiyCi
#jPItHks8emiLWmXtJpyWLOzvOEzJYT8ldM2ZIA4PMjrMCHp/RJEPxYmnvBDE5jDc
#wtwri1cOWfH2Ui995u4JbEBhML3JBwBocgqwA67/5QH5svEl2VVs18iCSW9FIhEU
#ZAH9/tR+B8CH52ug0B/5+D21SkpT85VXBq/GBc+jyPGlUZ+7PrhDB1cYs3VRCkLz
#DLU3mDgG3mU8aVlvnF8rUL0jNnymh/xaMcYLMptCb+0VRskST90iwss8W7pkVXjm
#PIw5O+Gboc+Cj75hWGK7GWoalZP9nJOZj8WHWFd2iDWWXRUIhV8YUeBoa8zJj8KZ
#kMUFochGU/8YDbPkqVg7JKjLlAwNkN/ZSCjHOxpuUVpxlI2SmVvvIKrEzHLcJf91
#p3uB3GUJN3tM15RNmFrHu0g78H0b4w0X1Kj+L+2x/QC1V46e5/uh8fgze6v2PBMn
#y7vz5p0RGhu3WkceoszISH5R+ZQZ0z25B3C7JLdeedsOHj9o+POOUmIlkXl1T7l3
#AfONVphJ5GvJpRHRk/NSi9XYEGfIGUm8wmiFDuqxSqZ3Yjp8+SuAak6gdlEuITt2
#qoB2DwuVs7ZOvDK3h2l3w7UqJs4FRySTZyEBhxHAaOKr+B98bbo7DJe3UIq64gB7
#IcU8ee3oJ4bct0Pg04EmMPf2kr7LtzvTUH7X/tHp+0g0/GjY7wzIxgx9gMTH7LWh
#brgXPS/RsBT+D3QABpNS4kTp1gkcPO8J3U0KqDQwMHxR3homw+9YYMxA41iyFyes
#TIc1IBgqwbB7gIzK2gs0IQByfKMKPGzIowFoD0OUrAKVNGlgs506hwujfbAMeDTu
#Dvj6VUYcgklEHOXxOVad9pi6Ok9YwnesUeqX8ZxFV007QqeDC1o/8z0T1QG1K8Lf
#nqs4S6hjPEWJMo/ZLGtERNggqRO5R3lXtjptBjCvdrAhjgvi7EEEFVlMt2mPawga
#Za2UIRfl6nI7oixSgVUABgDR90JsMDcc/OJGRRlvHVrmANeJFTG2X0jiL7m7I3q1
#CdmC1uAIl5kP7VcphYcY1jy9ab1FbOQaS4fQv37PgnSuooWcHh7Of2RKRTnTKmJy
#Wt5iSJKfMe13rav9/5h9ytdVyUD9+ALRA7CYPoMnFOxfja0Rlh7vLo8AMThxZDEd
#nO7xOa3QkOAtrwyf18EZsqd92DbK8sgXKIGlByS+mcLF35I4oJKPJrOtOHmMKdzE
#O5Ch+SSsVfB2N9035g87nVMD/vhaPoZBEPQHh4Yix/o3PjOo/gS35tQsp2mkSwQu
#q0fC+5O9sabTtFL4eNAQuLcHNFVdbye2qxoacgRlOAoNL1GbZCCXkwbV+nlKxZU+
#Y5ehG3+jw7R8PSzvtzBUQZ1zB9U4OrrANg2VfkZMhdB4FTc3B4kDVvnGCxixTMHf
#TS4hX5s7U5B2Gg63mjhrBZvi8aTIKfqeC3EdTZa2dZbiaTwfTnY7xD5GxN70o4MC
#H7Gw8epbwKyLvUQnkVE/ArrgmkjL32/uyS545BbSzjC1/NuhoaUV/R6LuCxJueek
#dco3ObXEIE1PYg2uITL4729BiIftK+upHAvGqJVGpVfQQOsmvOHuxq5Bw0TnQDBl
#HVv9f4pKDTFFOUNdQhvAWqgwJYS8VaNXHwe2oLAMw59M4zGnI6e7gtbrBdMAcFnO
#rpO3pSZpnbpJl2WFb/vrh1tLT6QbWOiJAgFMrOBM5drYCeoXZ11uBQBuocmX942G
#MRTJ6B7zZOjMYOOlPEiD614pMGK1BM5qVgaX6AjbAVQFMFX1kFnVtIZViAGk5SAX
#iwpHJ6/LgqwaH2nu5wrf1cnuoIx6d/eNXcXxpuZIjY1Y0kKvYZU/xdWEpk9ZwrKL
#bfzJKNsTFznNDIZhDqQ+hSIW6yzHLp5vUf/4IEY6btvfx2uB98xDwuwt66hc5cZc
#blAfS4fAe1KzAp4PRhfyBlhUNmZ1BFNjJDmCEN5MbjKsT59dySIMqU2EjNa8DAKj
#0Cv2AVtrvWrVqoYu+sQcz3ZLIx2mxrJqtXhBXzD9eGecucpBpqUx2WCAoin1UHP2
#hIoLr3gnZbcywp6RU3RUOmE3EHZpsuNR2oN4u9r31jnCG5hoi/7yKeD+kDHn3jLt
#bVgKLGybBYaQAHerGHMPr03iaeTo3bmXRRdwjRlOhyQVSg1GVzUAkiS/Qr2vs0Nw
#mf35V/IeXPAfSIjVb5yA4shkCBU9sw3zq4hNxrSi7qGuHcJjBvcH9W6FVAxCBjyp
#k7Eh0B7ZBw2ouj+nQaS8tMAUiTM1K7122s0Ts0SIAT122vJmhDvBi0duCw4W1E4D
#kLZM9yXtFbzYA/1Mr/ymlfyfjEwj2nXvFJ1W4aMn54BL0OQc3uoCfNo9zazq/U3N
#AFCbLfcV6iFqJYXG+ymhCsXl9AhKmv8qM7+h1D9kVqVe/OtbCeFFKCxM9TkC4yQx
#MFCiac/Slv9xJ+df8tayo9EHltOjHLnu9zl03xTACBTsB/7N0IltK4FzQ4l99irz
#eGSyGaROGuXlx5qdmriEemugWa6zgRSa9bhv15qNXGc9X4iUbJSjJuEBMOqd8gMd
#pDdCMLED+Mpq5uAckwJbDXSH5ANz7sWWx1j506VLgoHqWTIZSYN/Usyubl/9i16l
#2NwnJii/uhA9hMEddWoZgU6jur7spe/xIV8GFj2VcBxLLIi6LrilcVwgurePZhwX
#cqCQqEdf52/iNV7/cCDtyrbIAOw58gv0eNeQ/qFsqvFEqWNgcBi80pnm7VHx3hKC
#P1soSfsQRdvVtXVDgSAnkptpCwZ5Vzfdw6r+k8Jb6j+ZPCiPCMJ/IdLEY33BeI+M
#AdPm4B+wBgtbR9ytAZSCYpW6KtYxj7tDmM/KH8PvOrkOr65fO4ktJYndcpm31Ykd
#g/1/I8eCI6qJLoXZIyIeCJVpXUV3if6Dy0ZBGQiC9K4/ZRb7EuNtODQHPGGQVvUt
#5Ihvm+ECO27BhCPLlNGEBKqN7/0Ucdnidk/4HJFQLx1UdB6RUwWMQ7z8ncDhGK5b
#G/rLjxLDm4m9Fw4gIIJ4/0PrvXOanL13fyFYq8amd18CjGGRhXr6Jf7CffuYVaLn
#aRtLOKpDK8r3Jg8nFJoxw+EZWWqnRW2M5eozvWUhKsJXu23Gl800dbjRsjR16k6g
#ywmnd7CPgBI2BMF7LQo+QvAQNQqnvejAasfgUAId4p8zkykN1dih6pJQ/+dR9U9m
#FRkzokh1SlAQuuZD1ezKl74v6SDcX1B7K3KsbCAQQ1hicsVvrx5sTEbJWKQR4scG
#u8ptr9dZ5WGR2y2+nrBHgdefJzS42sR/OHsiY4sfNF19zffBTfeqLPfD9TazZStS
#ZOMdW4wAo2YUD8/JnqN2l7TAHsRMze2XPEJZXlLj/OiAqac7ERyPq98oIERWggdd
#+3HUOy2o0Fs/e8qDp/zVJ9LJZJlcOA9edmaHdy4Bu+alxKIsugiDZ7SZGgmln657
#kXVpdKyZMH1AuiE3dcggC1CK8qy4KZtufloch2DVyJ5Gvay3jLY4ZDjvxcC5nKAr
#tRDnelF/6UVMiyPaFvwdp/NRBeO3+5RWGdbMf+WKI/6GRKJKX9IphH2GoRdVKrS6
#QgB637VDw2TMLT/u14QawRDqBpPO73pJZHjH9C3KMiREkel0107RbRONdAt2zgPM
#3SRXLoHko6azRKlGcbBns5Rzv2SSyOOynsKu96xTDqlD7b+E2g3zjq2fCOu7LxKl
#Y8sl74AQA1wQh3wr6aIbzQB8HFKZkLM+2G8Bf7Zu0lwSTm/oH/RQA4zXRO9zt38Y
#E6mWak4eS4lIlJyFflT8KcBhluhg99yX22jzhfYohmuhdnrdxaWtywoNspqIFtDA
#/8YdMmoK7fVaHWIJwNd2ssQqAUzaMVxWqcD3V1IB/EkRheN1dURy0iBxCkwXTzrj
#I6RXAA1Dl6qcXnbROsAjgnG+lFu7LizgenG9lpt43vj7f3p4nfxkcOfXdE5ZbtY/
#zmdVP0Q/Jrgg9LSurTkTyHdj6b+a4NJXCszxwR+tHxw/YGmQOCTuRED6LCLm3Em7
#HK7q3sNT6wPQbkvGtNb/5Kb+4D+4hcXgdgfIl+EHyDysZUPkzQp9rCaeY5ugsoFt
#f1E7qH9tb6Hojxj1ux2kQKRCdtpQSoB6pRM+rLcfxWYNLZF4uEJfI8/+m0nOW2wD
#5UbYlG3PBY92nLlxNVeMW9tUCdtJUqwHsDqmCOuPuSOWPzbClkTBXHWcpYgj3OeE
#/8U7Y04S5wwp5dbZIFoeBNzahZZyVFmB2t6ZYPVaQir4Xe3UZw+0GvdHT1sgE8O8
#bAAbk7KNb8KAB6IQsn/jiaw4LsXIJijiuwj1aTrTsyqnLymqAh/KeY1/royz9KSQ
#A7wyivazVNOaxP/jc2rfjcRFZKhAI2MABZDpRUqFyuTUO1YpDP8B2C0Ht55c+Z3k
#iuSQM2eJSxZM5e1pZDFq5guV+cl5P4YE1UL4nfQagRhfxHwvxm7XGhovFbvdIaSA
#Bitwf6uCNgziVPjC+S6YtTdrH2kznlf92ucBzBEtkgo1UHR++q9noBJc7bsTDKyL
#nBvaLqNa8QsnGHO6IA2t3C4tpL3cUrs4sBP4/08RYk/GR9r0ZJMQrCRUkBzDZGd9
#p/pyB+LzPAfVvBbP1GA6G2FfgDgVMUppbhK/z7hOQxa2IZUBDCZjgslfkSJ4akMi
#SCacUwBS5yP9CeRn24Nd8x/hGpaDGwIe3L8fQFD5k3YvXRRx/IvQ7o1eH11K4Cq0
#CYF/dffjpwIMCfD2hK/nizIeOZAbZNvdf+8vd3H4KhCt2JD07BJDB9rPBCMz4DpS
#BjTPA9eVBAsl5eUIliy2WBNNTVoEclg0NanQFleq6gzW4aT2IGR0EiqeG0lDYpPe
#NBVg5mUG39nS9FpwHQaPX6fYo2fQLfdRrelhiDSjCXQd11pX06RcOONFkXj3xdwI
#H0Spz72oYOOMMLiaWNHCNLclJskKZJwFjr1FPBQRiH4eGaDwUh2Ot2nW/qHUNiPn
#xlQLXj8GxcOVWe/wDk0856yly/GOx/Y8Q2CT/f+ownBFSC0lfdMGMmU2n94D0EHb
#Ce8DnamSTJX7LisOLR5mtdRiAIxTJjWq1l4UCIFbZ+glkh2hWiDfIf3f5QR77qd6
#YwMZDyy4ef63sLfTGBDSKwV4ejB4jd0n5ENFJKVlO8lSP+EWm5lsRz8aH6zWz0gw
#46sYtYqj6V80mGTaCPQvcUPkATVyZ+9JRpxU22RToEPcPNNpUkziXSdisGUYeqr2
#/gPJpSAn0tTvuYSEZvfBJZaE+R6STRp8EZrpXwqxhA7PbgvwVO5mFy14E/BQ8b/m
#DxBbpePr4YnoJSdy3x0OPZc0u4OqAB4u1QRFi0ZIAFvGLeJ0bWujEMOvXADlgarf
#JDUe1I0ajbFPs98ddRceu5lI09879sHdN5GSPxUBRtOq4vpiGUIGjglkoPTngcgy
#BTcgX0N29/0pPPkQzRHXvmOvIrelq3RewsaAhkLDedcYXRFmi1093unVMF6N35v6
#2iE4+gwqq2bna6XGBQisRdjDY+hIAw/g9atoQq9WfF2OKy2UcER3wKfcYqvBp1ri
#yjgTwD5XJiI8LibWja67dqJCq70RftJnw46upjWHcgP1rotpP/Z+FfY3WEfyvub4
#7Bddiiz1PAcWdGw9Rd6iQOkClELYNF+/ljYXOaUFDYc=
#-----END SIGNATURE-----
