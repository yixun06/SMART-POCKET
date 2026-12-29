"use strict";
// Business dates are Malaysia dates, regardless of client clock or host locale.
// Modern Malaysia uses UTC+08. Validate roundtrip with the named time zone.
const formatter=new Intl.DateTimeFormat("en-CA",{timeZone:"Asia/Kuala_Lumpur",year:"numeric",month:"2-digit",day:"2-digit"});
function malaysiaDay(ms){
  if(!Number.isFinite(ms))throw new Error("invalid date");
  const fields=Object.fromEntries(formatter.formatToParts(new Date(ms)).map(p=>[p.type,p.value]));
  return fields.year+"-"+fields.month+"-"+fields.day;
}
function midnight(day){
  if(typeof day!=="string"||!/^20[0-9]{2}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])$/.test(day))throw new Error("invalid business day");
  const ms=Date.parse(day+"T00:00:00+08:00");
  if(!Number.isFinite(ms)||malaysiaDay(ms)!==day)throw new Error("invalid date");
  return ms;
}
function advance(day,n){
  if(!Number.isSafeInteger(n)||n<0||n>36500)throw new Error("invalid interval");
  const next=malaysiaDay(midnight(day)+n*86400000);
  midnight(next);
  return next;
}
module.exports={malaysiaDay,midnight,advance};