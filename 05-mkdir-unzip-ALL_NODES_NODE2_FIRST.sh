#!/bin/bash
source /stage/setup.ini

#create directory before unzip
rm -rf /u01/app/

mkdir -p /u01/app/19.0.0/grid
mkdir -p /u01/app/grid
mkdir -p /u01/app/oracle/product/19.0.0/dbhome_1
chown -R grid:oinstall /u01
chown -R oracle:oinstall /u01/app/oracle
chmod -R 775 /u01

#ref: https://docs.oracle.com/en/database/oracle/oracle-database/19/cwlin/about-creating-oracle-base-oracle-home-directories.html

rm -rf /stage/patch/*
mkdir -p /stage/patch/${GI_RU}
if [ -n "${GI_MRP:-}" ]; then
  mkdir -p /stage/patch/${GI_MRP}
fi
if [ -n "${DB_DPBP:-}" ]; then
  mkdir -p /stage/patch/${DB_DPBP}
fi
for dir in $(echo "${GI_ONEOFF:-}" | tr ',' ' '); do
    mkdir -p /stage/patch/$dir
done

if [ -n "$OJVM" ]; then
  mkdir -p /stage/patch/${OJVM}
fi
chown -R grid:oinstall /stage /stage/*
chmod -R 775 /stage/patch

if [ "$(hostname)" = "${NODE1_HOSTNAME}" ] 
then

if ! ls /stage/LINUX.X64_193000_grid_home.zip >/dev/null 2>&1; then
    echo "/stage/LINUX.X64_193000_grid_home.zip does not exist,exit ."
    exit 1
fi

if ! ls /stage/LINUX.X64_193000_db_home.zip >/dev/null 2>&1; then
    echo "/stage/LINUX.X64_193000_db_home.zip does not exist,exit ."
    exit 1
fi

if ! ls /stage/p${GI_RU}*.zip >/dev/null 2>&1; then
    echo "/stage/p${GI_RU}*.zip does not exist,exit ."
    exit 1
fi

if [ -n "${GI_MRP:-}" ] && ! ls /stage/p${GI_MRP}*.zip >/dev/null 2>&1; then
    echo "/stage/p${GI_MRP}*.zip does not exist,exit ."
    exit 1
fi


echo "-----------------------------------------------------------------"
echo -e "${INFO}`date +%F' '%T`: unzip software now..."
echo "-----------------------------------------------------------------"

su - grid -c "cd ${GI_HOME};unzip /stage/LINUX.X64_193000_grid_home.zip >/tmp/unzip_grid.log"
su - oracle -c "cd ${DB_HOME};unzip /stage/LINUX.X64_193000_db_home.zip > /tmp/unzip_db.log"

su - grid -c "cd ${GI_HOME};mv OPatch OPatch.`date +%F-%T`;unzip /stage/p6880*.zip" >/tmp/unzip_p688.log
su - oracle -c "cd ${DB_HOME};mv OPatch OPatch.`date +%F-%T`;unzip /stage/p688*.zip" > /tmp/unzip_db_p688.log

cd /stage/patch/${GI_RU}; 
su grid -c "unzip /stage/p${GI_RU}*.zip" >/tmp/unzip_p${GI_RU}.log
if [ -n "${GI_MRP:-}" ]; then
  cd /stage/patch/${GI_MRP}; 
  su grid -c "unzip /stage/p${GI_MRP}*.zip" >/tmp/unzip_p${GI_MRP}.log
fi
if [ -n "${DB_DPBP:-}" ]; then
  cd /stage/patch/${DB_DPBP}; 
  su oracle -c "unzip /stage/p${DB_DPBP}*.zip" >/tmp/unzip_p${DB_DPBP}.log
fi

#unzip GI oneoff patch
for dir in $(echo "${GI_ONEOFF:-}" | tr ',' ' '); do
    su grid -c "unzip -o /stage/p${dir}*.zip -d /stage/patch/$dir " > /tmp/${dir}.log 
done

#unzip DB oneoff patch
for dir in $(echo "${DB_ONEOFF:-}" | tr ',' ' '); do
    su oracle -c "unzip -o /stage/p${dir}*.zip -d /stage/patch/$dir " > /tmp/${dir}.log 
done

if [ -n "$OJVM" ]; then
  cd /stage/patch/${OJVM}; 
  su oracle -c "unzip /stage/p${OJVM}*.zip" >/tmp/unzip_p${OJVM}.log
fi

#unzip stubs.tar, this is only for RHEL9
OSVER=`cat /etc/redhat-release  | awk '{ print $(NF-1) }' | awk -F. '{ print $1 }'`

if [ "$OSVER" = "9" ]; then
  su - grid -c "mkdir /stage/patch/35775632;cd /stage/patch/35775632;unzip /stage/p35775632_190000_Linux*.zip" > /tmp/unzip_stubs.log

  su - grid -c "cd  ${GI_HOME}/lib/stubs; tar -xvf /stage/patch/35775632/stubs.tar" > /tmp/tar_stubs.log

  su - oracle -c "cd  ${DB_HOME}/lib/stubs; tar -xvf /stage/patch/35775632/stubs.tar" > /tmp/tar_stubs.log
fi


echo "-----------------------------------------------------------------"
echo -e "${INFO}`date +%F' '%T`: unzip software done..."
echo "-----------------------------------------------------------------"
fi
