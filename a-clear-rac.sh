#!/bin/bash

source /stage/setup.ini

gi_part=$(echo "$GI_BASE" | cut -d'/' -f2)
db_part=$(echo "$DB_BASE" | cut -d'/' -f2)
rm -rf "/$gi_part"
rm -rf "/$db_part"
rm -rf /etc/oratab /etc/oraInst* /etc/oracle
rm -rf /etc/init.d/ohas*  /etc/init.d/init.ohasd
rm -rf /stage/patch

rm -rf /tmp/.oracle
rm -rf /var/tmp/.oracle
rm -rf /tmp/ora*
rm -rf /tmp/CVU*
rm -rf /tmp/Ora*
rm -rf /tmp/hsperfdata*


