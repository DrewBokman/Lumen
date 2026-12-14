--!optimize 2
-- LumenLuau (minified). Readable source, documentation and license (MIT): https://github.com/DrewBokman/Lumen
local Lumen={}
local byte,sub,find,gsub,char,format=string.byte,string.sub,string.find,string.gsub,string.char,string.format
local concat=table.concat
local match=string.match
local unpack=table.unpack or unpack
local pack=table.pack or function(...)
return{n=select("#",...),...}
end
local clone=table.clone
local clear=table.clear
local create=table.create or function()
return{}
end
local floor=math.floor
local KEYWORDS={}
for word in string.gmatch(
"and break do else elseif end false for function if in local nil not or repeat return then true until while",
"%S+"
)do
KEYWORDS[word]=true
end
local SYMBOLS3={["..."]=true,["..="]=true,["//="]=true}
local SYMBOLS2={}
for symbol in string.gmatch("== ~= <= >= .. // += -= *= /= %= ^= -> ::","%S+")do
SYMBOLS2[symbol]=true
end
local SYMBOLS1={}
for symbol in string.gmatch("+-*/%^#<>=(){}[];:,.?|&@",".")do
SYMBOLS1[symbol]=true
end
local ESCAPES={
n="\n",t="\t",r="\r",a="\a",b="\b",f="\f",v="\v",
["\\"]="\\",['"']='"',["'"]="'",["`"]="`",["{"]="{",["\n"]="\n",
}
local function utf8Char(code)
if utf8 then
return utf8.char(code)
end
if code<0x80 then
return char(code)
elseif code<0x800 then
return char(0xC0+floor(code/64),0x80+code%64)
elseif code<0x10000 then
return char(0xE0+floor(code/4096),0x80+floor(code/64)%64,0x80+code%64)
end
return char(0xF0+floor(code/262144),0x80+floor(code/4096)%64,0x80+floor(code/64)%64,0x80+code%64)
end
local function lex(src:string,chunkName:string)
local kinds,values,lines={},{},{}
local count=0
local pos,line=1,1
local braces={}
local function fail(message,near)
error(format("%s:%d: %s near '%s'",chunkName,line,message,near),0)
end
local function push(kind,value,atLine)
count+=1
kinds[count]=kind
values[count]=value
lines[count]=atLine or line
end
local function readLong(start)
local _,openEnd,equals=find(src,"^%[(=*)%[",start)
if not openEnd then
return nil
end
local closeStart,closeEnd=find(src,"]"..equals.."]",openEnd+1,true)
if not closeStart then
fail("unfinished long string or comment","<eof>")
end
local text=sub(src,openEnd+1,closeStart-1)
local _,newlines=gsub(text,"\n","")
line+=newlines
pos=closeEnd+1
if byte(text,1)==13 then
text=sub(text,byte(text,2)==10 and 3 or 2)
elseif byte(text,1)==10 then
text=sub(text,2)
end
return text
end
local function readQuoted(start,stopClass)
local parts,n={},0
local p=start
while true do
local s=find(src,stopClass,p)
if not s then
fail("unfinished string","<eof>")
end
local c=byte(src,s)
n+=1
parts[n]=sub(src,p,s-1)
if c==10 then
fail("unfinished string",sub(src,start-1,s-1))
elseif c~=92 then
pos=s+1
return concat(parts,"",1,n),c
end
local e=sub(src,s+1,s+1)
n+=1
if ESCAPES[e]then
parts[n]=ESCAPES[e]
if e=="\n"then
line+=1
end
p=s+2
elseif e=="\r"then
parts[n]="\n"
line+=1
p=s+2
if byte(src,p)==10 then
p+=1
end
elseif find(e,"^%d")then
local _,digitsEnd,digits=find(src,"^(%d%d?%d?)",s+1)
local value=tonumber(digits)
if value>255 then
fail("escape sequence too large","\\"..digits)
end
parts[n]=char(value)
p=digitsEnd+1
elseif e=="x"then
local _,hexEnd,hex=find(src,"^x(%x%x)",s+1)
if not hexEnd then
fail("invalid escape sequence","\\x")
end
parts[n]=char(tonumber(hex,16))
p=hexEnd+1
elseif e=="u"then
local _,hexEnd,hex=find(src,"^u{(%x+)}",s+1)
if not hexEnd then
fail("invalid escape sequence","\\u")
end
parts[n]=utf8Char(tonumber(hex,16))
p=hexEnd+1
elseif e=="z"then
local _,spaceEnd,space=find(src,"^z(%s*)",s+1)
local _,newlines=gsub(space,"\n","")
line+=newlines
parts[n]=""
p=spaceEnd+1
else
if e==""then
fail("unfinished string","<eof>")
end
parts[n]=e
p=s+2
end
end
end
local function readInterpolated(start,isFirst,startLine)
local text,stop=readQuoted(start,"[\\`{\n]")
if stop==96 then
push(isFirst and"string"or"interpEnd",text,startLine)
else
push(isFirst and"interpBegin"or"interpMid",text,startLine)
braces[ #braces+1]="interpolation"
end
end
local function readNumber()
local s,e=find(src,"^0[xX][%x_]*",pos)
local text,value
if s then
text=sub(src,s,e)
value=tonumber((gsub(sub(text,3),"_","")),16)
else
s,e=find(src,"^0[bB][01_]*",pos)
if s then
text=sub(src,s,e)
value=tonumber((gsub(sub(text,3),"_","")),2)
else
s,e=find(src,"^[%d_]*%.?[%d_]*",pos)
local _,exponentEnd=find(src,"^[eE][%+%-]?%d+",e+1)
if exponentEnd then
e=exponentEnd
end
text=sub(src,s,e)
value=tonumber((gsub(text,"_","")))
end
end
if find(src,"^[%w_]",e+1)then
local _,wordEnd=find(src,"^[%w_%.]*",e+1)
fail("malformed number",sub(src,pos,wordEnd))
end
if value==nil then
fail("malformed number",text)
end
push("number",value)
pos=e+1
end
if byte(src,1)==35 then
pos=(find(src,"\n",1,true)or#src+1)
end
while true do
local c=byte(src,pos)
if c==nil then
break
end
if c==10 then
line+=1
pos+=1
elseif c==32 or c==9 or c==13 or c==11 or c==12 then
pos+=1
elseif c==45 and byte(src,pos+1)==45 then
pos+=2
if not(byte(src,pos)==91 and readLong(pos))then
pos=find(src,"\n",pos,true)or#src+1
end
elseif(c>=97 and c<=122)or(c>=65 and c<=90)or c==95 then
local _,e=find(src,"^[%w_]+",pos)
local word=sub(src,pos,e)
if KEYWORDS[word]then
push(word)
else
push("name",word)
end
pos=e+1
elseif(c>=48 and c<=57)or(c==46 and find(src,"^%d",pos+1))then
readNumber()
elseif c==34 or c==39 then
local startLine=line
local text=readQuoted(pos+1,c==34 and'[\\"\n]'or"[\\'\n]")
push("string",text,startLine)
elseif c==96 then
readInterpolated(pos+1,true,line)
elseif c==91 and find(src,"^%[=*%[",pos)then
local startLine=line
push("string",readLong(pos),startLine)
elseif c==123 then
braces[ #braces+1]="table"
push("{")
pos+=1
elseif c==125 then
local top=braces[ #braces]
braces[ #braces]=nil
if top=="interpolation"then
readInterpolated(pos+1,false,line)
else
push("}")
pos+=1
end
else
local three,two,one=sub(src,pos,pos+2),sub(src,pos,pos+1),sub(src,pos,pos)
if SYMBOLS3[three]then
push(three)
pos+=3
elseif SYMBOLS2[two]then
push(two)
pos+=2
elseif SYMBOLS1[one]then
push(one)
pos+=1
else
fail("unexpected symbol",one)
end
end
end
push("eof")
return kinds,values,lines
end
local BINARY_PRIORITY={
["or"]={1,1},
["and"]={2,2},
["<"]={3,3},[">"]={3,3},["<="]={3,3},[">="]={3,3},["~="]={3,3},["=="]={3,3},
[".."]={5,4},
["+"]={6,6},["-"]={6,6},
["*"]={7,7},["/"]={7,7},["//"]={7,7},["%"]={7,7},
["^"]={10,9},
}
local UNARY_PRIORITY=8
local COMPOUND_OPS={
["+="]="+",["-="]="-",["*="]="*",["/="]="/",
["//="]="//",["%="]="%",["^="]="^",["..="]="..",
}
local BLOCK_END={["end"]=true,["else"]=true,["elseif"]=true,["until"]=true,eof=true}
local CONTINUE_IS_NAME={["="]=true,["("]=true,["."]=true,["["]=true,[":"]=true,[","]=true,["{"]=true,string=true}
for op in pairs(COMPOUND_OPS)do
CONTINUE_IS_NAME[op]=true
end
local UPVALUES,VARARGS,RESULT=1,2,3
local FIRST_SLOT_OFFSET=3
local ARITHMETIC_OPS={["+"]=true,["-"]=true,["*"]=true,["/"]=true,["//"]=true,["%"]=true,["^"]=true}
local function sizedTable(arrayCount,hashCount)
local t=create(arrayCount)
for i=1,arrayCount do
t[i]=true
end
if hashCount>0 then
local size=1
while size<hashCount do
size*=2
end
for i=1,size do
t[i+0.5]=true
end
end
clear(t)
return t
end
local function isMultiValue(node)
local k=node.k
return k=="Call"or k=="Method"or k=="Vararg"
end
local function allSimple(nodes)
for _,node in nodes do
local k=node.k
if not(k=="Const"or k=="LocalVar"or k=="Upvalue"or k=="Vararg")then
return false
end
end
return true
end
local CALLEE=nil
local function invoke(o,name,...)
local f=o[name]
CALLEE=f
return f(o,...)
end
local function parse(src:string,chunkName:string)
local K,V,L=lex(src,chunkName)
local p=1
local fs
local expr,block,statements,parseType
local function describe(i)
local k=K[i]
if k=="name"or k=="number"or k=="string"then
return tostring(V[i])
elseif k=="eof"then
return"<eof>"
elseif k=="interpBegin"or k=="interpMid"or k=="interpEnd"then
return"`"..V[i]
end
return k
end
local function fail(message)
error(format("%s:%d: %s near '%s'",chunkName,L[p],message,describe(p)),0)
end
local depth=0
local function deeper(what)
depth+=1
if depth>1000 then
error(format("%s:%d: Exceeded allowed recursion depth; simplify your %s to make the code compile",chunkName,L[p],what),0)
end
end
local function accept(kind)
if K[p]==kind then
p+=1
return true
end
return false
end
local function expect(kind)
if K[p]~=kind then
fail(format("'%s' expected",kind))
end
p+=1
end
local function expectClosing(kind,opener,openLine)
if K[p]~=kind then
if L[p]==openLine then
fail(format("'%s' expected",kind))
end
fail(format("'%s' expected (to close '%s' at line %d)",kind,opener,openLine))
end
p+=1
end
local function expectName()
if K[p]~="name"then
fail("<name> expected")
end
local name=V[p]
p+=1
return name
end
local function openFunction()
fs={
parent=fs,
active={},
nactive=0,
maxSlot=FIRST_SLOT_OFFSET,
upvals={},
upvalLookup={},
isVararg=false,
loops=0,
}
return fs
end
local function newLocals(names)
local vars={}
for i,name in names do
vars[i]={name=name,slot=FIRST_SLOT_OFFSET+fs.nactive+i,captured=false}
end
return vars
end
local function activate(vars)
for _,var in vars do
fs.nactive+=1
fs.active[fs.nactive]=var
end
local top=FIRST_SLOT_OFFSET+fs.nactive
if top>fs.maxSlot then
fs.maxSlot=top
end
end
local function findLocal(f,name)
local active=f.active
for i=f.nactive,1,-1 do
if active[i].name==name then
return active[i]
end
end
return nil
end
local function findUpvalue(f,name)
local parent=f.parent
if not parent then
return nil
end
local key,desc
local var=findLocal(parent,name)
if var then
var.captured=true
key=var
desc={fromParentLocal=true,index=var.slot}
else
local parentIndex=findUpvalue(parent,name)
if not parentIndex then
return nil
end
key="upvalue"..parentIndex
desc={fromParentLocal=false,index=parentIndex}
end
local index=f.upvalLookup[key]
if not index then
index= #f.upvals+1
f.upvals[index]=desc
f.upvalLookup[key]=index
end
return index
end
local function resolve(name)
local var=findLocal(fs,name)
if var then
return{k="LocalVar",var=var}
end
local index=findUpvalue(fs,name)
if index then
return{k="Upvalue",index=index}
end
return{k="Global",name=name}
end
local function skipGenericParams()
expect("<")
repeat
expectName()
accept("...")
if accept("=")then
parseType()
end
until not accept(",")
expect(">")
end
local function skipTypeArgs()
expect("<")
if K[p]~=">"then
repeat
parseType()
until not accept(",")
end
expect(">")
end
local function skipTableType()
expect("{")
while K[p]~="}"do
if K[p]=="name"and(V[p]=="read"or V[p]=="write")and(K[p+1]=="name"or K[p+1]=="[")then
p+=1
end
if accept("[")then
parseType()
expect("]")
expect(":")
parseType()
elseif K[p]=="name"and K[p+1]==":"then
p+=2
parseType()
else
parseType()
end
if not(accept(",")or accept(";"))then
break
end
end
expect("}")
end
local function skipSimpleType()
local k=K[p]
if k=="nil"or k=="true"or k=="false"or k=="string"then
p+=1
elseif k=="name"then
if V[p]=="typeof"and K[p+1]=="("then
p+=2
expr()
expect(")")
else
p+=1
if accept(".")then
expectName()
end
if K[p]=="<"then
skipTypeArgs()
end
accept("...")
end
elseif k=="{"then
skipTableType()
elseif k=="("or k=="<"then
if k=="<"then
skipGenericParams()
end
expect("(")
if K[p]~=")"then
repeat
if K[p]=="name"and K[p+1]==":"then
p+=2
end
parseType()
until not accept(",")
end
expect(")")
if accept("->")then
parseType()
end
elseif k=="..."then
p+=1
parseType()
else
fail("type expected")
end
while accept("?")do
end
end
parseType=function()
if not accept("|")then
accept("&")
end
skipSimpleType()
while K[p]=="|"or K[p]=="&"do
p+=1
skipSimpleType()
end
end
local function skipOptionalAnnotation()
if accept(":")then
parseType()
end
end
local function skipAttributes()
while accept("@")do
if K[p]=="["then
local depth=0
repeat
if K[p]=="["then
depth+=1
elseif K[p]=="]"then
depth-=1
elseif K[p]=="eof"then
fail("']' expected")
end
p+=1
until depth==0
else
expectName()
end
end
end
local function exprList()
local list={expr()}
while accept(",")do
list[ #list+1]=expr()
end
return list
end
local function funcBody(isMethod,name,line)
local f=openFunction()
if K[p]=="<"then
skipGenericParams()
end
local names={}
if isMethod then
names[1]="self"
end
expect("(")
if K[p]~=")"then
repeat
if accept("...")then
f.isVararg=true
skipOptionalAnnotation()
break
end
names[ #names+1]=expectName()
skipOptionalAnnotation()
until not accept(",")
end
expect(")")
skipOptionalAnnotation()
local params=newLocals(names)
activate(params)
local body=block()
expectClosing("end","function",line)
fs=f.parent
return{
k="Function",
params=params,
isVararg=f.isVararg,
body=body,
upvals=f.upvals,
maxSlot=f.maxSlot,
name=name,
line=line,
}
end
local function tableConstructor()
local line=L[p]
expect("{")
local items={}
while K[p]~="}"do
if K[p]=="["then
p+=1
local key=expr()
expect("]")
expect("=")
items[ #items+1]={key=key,value=expr()}
elseif K[p]=="name"and K[p+1]=="="then
local key={k="Const",value=V[p]}
p+=2
local value=expr()
if value.k=="Function"and value.name==nil then
value.name=key.value
end
items[ #items+1]={key=key,value=value}
else
items[ #items+1]={value=expr()}
end
if not(accept(",")or accept(";"))then
break
end
end
expectClosing("}","{",line)
return{k="Table",items=items}
end
local function callArgs()
local k=K[p]
if k=="string"then
local value=V[p]
p+=1
return{{k="Const",value=value}}
elseif k=="{"then
return{tableConstructor()}
end
local line=L[p]
expect("(")
if accept(")")then
return{}
end
local args=exprList()
expectClosing(")","(",line)
return args
end
local function primaryExpr()
if K[p]=="name"then
return resolve(expectName())
elseif K[p]=="("then
local line=L[p]
p+=1
local inner=expr()
expectClosing(")","(",line)
return{k="Paren",inner=inner}
end
fail("unexpected symbol")
end
local function suffixedExpr()
local e=primaryExpr()
local outerDepth=depth
while true do
local k=K[p]
local line=L[p]
if k=="."then
p+=1
e={k="Index",obj=e,key={k="Const",value=expectName()},line=line}
elseif k=="["then
p+=1
local keyLine=L[p]
local key=expr()
expect("]")
if key.k=="Call"or key.k=="Method"then
keyLine=key.line
end
e={k="Index",obj=e,key=key,line=keyLine}
elseif k==":"then
p+=1
line=L[p]
local name=expectName()
e={k="Method",obj=e,name=name,args=callArgs(),line=line}
elseif k=="("or k=="string"or k=="{"then
e={k="Call",fn=e,args=callArgs(),line=line}
else
depth=outerDepth
return e
end
deeper("expression")
end
end
local function ifExpr()
p+=1
local outerDepth=depth
local conds,values={expr()},{}
expect("then")
values[1]=expr()
while accept("elseif")do
deeper("expression")
conds[ #conds+1]=expr()
expect("then")
values[ #values+1]=expr()
end
expect("else")
local node={k="IfExpr",conds=conds,values=values,elseValue=expr()}
depth=outerDepth
return node
end
local function interpolatedString()
local strings,exprs={V[p]},{}
p+=1
while true do
exprs[ #exprs+1]=expr()
local k=K[p]
if k~="interpMid"and k~="interpEnd"then
fail("malformed interpolated string")
end
strings[ #strings+1]=V[p]
p+=1
if k=="interpEnd"then
break
end
end
return{k="Interpolated",strings=strings,exprs=exprs}
end
local function simpleExpr()
local k=K[p]
if k=="number"or k=="string"then
local value=V[p]
p+=1
return{k="Const",value=value}
elseif k=="nil"then
p+=1
return{k="Const",value=nil}
elseif k=="true"then
p+=1
return{k="Const",value=true}
elseif k=="false"then
p+=1
return{k="Const",value=false}
elseif k=="..."then
if not fs.isVararg then
fail("cannot use '...' outside a vararg function")
end
p+=1
return{k="Vararg"}
elseif k=="{"then
return tableConstructor()
elseif k=="function"or k=="@"then
local line=L[p]
skipAttributes()
expect("function")
return funcBody(false,nil,line)
elseif k=="if"then
return ifExpr()
elseif k=="interpBegin"then
return interpolatedString()
end
return suffixedExpr()
end
local function subExpr(limit)
local outerDepth=depth
deeper("expression")
local e
local k=K[p]
local startLine=L[p]
if k=="not"or k=="-"or k=="#"then
p+=1
local line=L[p]
local operand=subExpr(UNARY_PRIORITY)
if k=="-"and operand.k=="Const"and type(operand.value)=="number"then
e={k="Const",value= -operand.value}
else
e={k="Unary",op=k,operand=operand,line=line}
end
else
e=simpleExpr()
while accept("::")do
parseType()
end
end
while true do
local op=K[p]
local priority=BINARY_PRIORITY[op]
if not priority or priority[1]<=limit then
break
end
p+=1
local line=L[p]
local right=subExpr(priority[2])
if right.k=="Const"and type(right.value)=="number"and ARITHMETIC_OPS[op]then
line=startLine
end
e={k="Binary",op=op,left=e,right=right,line=line}
deeper("expression")
end
depth=outerDepth
return e
end
expr=function()
return subExpr(0)
end
local function checkAssignable(e)
local k=e.k
if k~="LocalVar"and k~="Upvalue"and k~="Global"and k~="Index"then
fail("syntax error")
end
end
local function loopBody()
fs.loops+=1
local body=block()
fs.loops-=1
return body
end
local function nameList()
local names={expectName()}
skipOptionalAnnotation()
while accept(",")do
names[ #names+1]=expectName()
skipOptionalAnnotation()
end
return names
end
local function statement()
if K[p]=="@"then
skipAttributes()
end
local line=L[p]
local k=K[p]
if k==";"then
p+=1
return nil
elseif k=="if"then
p+=1
local conds,blocks={expr()},{}
expect("then")
blocks[1]=block()
while accept("elseif")do
conds[ #conds+1]=expr()
expect("then")
blocks[ #blocks+1]=block()
end
local elseBlock=nil
if accept("else")then
elseBlock=block()
end
expectClosing("end","if",line)
return{k="If",conds=conds,blocks=blocks,elseBlock=elseBlock}
elseif k=="while"then
p+=1
local cond=expr()
expect("do")
local body=loopBody()
expectClosing("end","while",line)
return{k="While",cond=cond,body=body}
elseif k=="do"then
p+=1
local body=block()
expectClosing("end","do",line)
return{k="Do",body=body}
elseif k=="for"then
p+=1
local names=nameList()
if#names==1 and accept("=")then
local start=expr()
expect(",")
local errorLine=L[p]
local limit=expr()
local step=nil
if accept(",")then
errorLine=L[p]
step=expr()
end
expect("do")
local saved=fs.nactive
local vars=newLocals(names)
activate(vars)
local body=loopBody()
fs.nactive=saved
expectClosing("end","for",line)
return{k="NumericFor",var=vars[1],start=start,limit=limit,step=step,body=body,errorLine=errorLine}
end
expect("in")
local errorLine=L[p]
local exprs=exprList()
expect("do")
local saved=fs.nactive
local vars=newLocals(names)
activate(vars)
local body=loopBody()
fs.nactive=saved
expectClosing("end","for",line)
return{k="GenericFor",vars=vars,exprs=exprs,body=body,errorLine=errorLine}
elseif k=="repeat"then
p+=1
local saved=fs.nactive
fs.loops+=1
local body=statements()
fs.loops-=1
expectClosing("until","repeat",line)
local cond=expr()
fs.nactive=saved
return{k="Repeat",body=body,cond=cond}
elseif k=="function"then
p+=1
local name=expectName()
local fullName=name
local target=resolve(name)
local isMethod=false
while K[p]=="."or K[p]==":"do
isMethod=K[p]==":"
p+=1
local key=expectName()
fullName..=(isMethod and":"or".")..key
target={k="Index",obj=target,key={k="Const",value=key}}
if isMethod then
break
end
end
return{k="Assign",targets={target},exprs={funcBody(isMethod,fullName,line)}}
elseif k=="local"then
p+=1
if accept("function")then
local name=expectName()
local vars=newLocals({name})
activate(vars)
return{k="LocalFunction",var=vars[1],func=funcBody(false,name,line)}
end
local names=nameList()
local exprs={}
if accept("=")then
exprs=exprList()
end
local vars=newLocals(names)
activate(vars)
return{k="Local",vars=vars,exprs=exprs}
elseif k=="break"then
if fs.loops==0 then
fail("no loop to break")
end
p+=1
return{k="Break"}
elseif k=="name"then
local word=V[p]
if word=="continue"and not CONTINUE_IS_NAME[K[p+1]]then
if fs.loops==0 then
fail("no loop to continue")
end
p+=1
return{k="Continue"}
end
local isExport=word=="export"and K[p+1]=="name"and V[p+1]=="type"
if isExport or(word=="type"and(K[p+1]=="name"or K[p+1]=="function"))then
p+=isExport and 2 or 1
if accept("function")then
local typeFunctionLine=L[p]
expectName()
local savedFs=fs
funcBody(false,nil,typeFunctionLine)
fs=savedFs
else
expectName()
if K[p]=="<"then
skipGenericParams()
end
expect("=")
parseType()
end
return nil
end
end
local e=suffixedExpr()
if K[p]=="="or K[p]==","then
local targets={e}
while accept(",")do
targets[ #targets+1]=suffixedExpr()
end
expect("=")
local exprs=exprList()
for _,target in targets do
checkAssignable(target)
end
return{k="Assign",targets=targets,exprs=exprs}
end
local op=COMPOUND_OPS[K[p]]
if op then
checkAssignable(e)
p+=1
return{k="CompoundAssign",target=e,op=op,value=expr()}
end
if e.k~="Call"and e.k~="Method"then
fail("syntax error")
end
return{k="CallStatement",call=e}
end
statements=function()
local list={}
local outerDepth=depth
while not BLOCK_END[K[p]]do
local line=L[p]
depth=outerDepth
deeper("block")
if K[p]=="return"then
p+=1
local exprs={}
if not BLOCK_END[K[p]]and K[p]~=";"then
exprs=exprList()
end
accept(";")
if not BLOCK_END[K[p]]then
fail("'end' expected")
end
list[ #list+1]={k="Return",exprs=exprs,line=line}
break
end
local s=statement()
if s then
s.line=s.errorLine or line
list[ #list+1]=s
end
end
depth=outerDepth
return list
end
block=function()
local saved=fs.nactive
local list=statements()
fs.nactive=saved
return list
end
local main=openFunction()
main.isVararg=true
local body=block()
if K[p]~="eof"then
fail("'<eof>' expected")
end
return{
k="Function",
params={},
isVararg=true,
body=body,
upvals={},
maxSlot=main.maxSlot,
name="main chunk",
line=0,
source=chunkName,
}
end
local bor,band,lshift,rshift=bit32.bor,bit32.band,bit32.lshift,bit32.rshift
local LBC_VERSION,LBC_TYPES_VERSION=6,1
local LOP={}
for number,name in{
"NOP","BREAK","LOADNIL","LOADB","LOADN","LOADK","MOVE","GETGLOBAL","SETGLOBAL",
"GETUPVAL","SETUPVAL","CLOSEUPVALS","GETIMPORT","GETTABLE","SETTABLE","GETTABLEKS",
"SETTABLEKS","GETTABLEN","SETTABLEN","NEWCLOSURE","NAMECALL","CALL","RETURN","JUMP",
"JUMPBACK","JUMPIF","JUMPIFNOT","JUMPIFEQ","JUMPIFLE","JUMPIFLT","JUMPIFNOTEQ",
"JUMPIFNOTLE","JUMPIFNOTLT","ADD","SUB","MUL","DIV","MOD","POW","ADDK","SUBK",
"MULK","DIVK","MODK","POWK","AND","OR","ANDK","ORK","CONCAT","NOT","MINUS",
"LENGTH","NEWTABLE","DUPTABLE","SETLIST","FORNPREP","FORNLOOP","FORGLOOP",
"FORGPREP_INEXT","FASTCALL3","FORGPREP_NEXT","NATIVECALL","GETVARARGS","DUPCLOSURE",
"PREPVARARGS","LOADKX","JUMPX","FASTCALL","COVERAGE","CAPTURE","SUBRK","DIVRK",
"FASTCALL1","FASTCALL2","FASTCALL2K","FORGPREP","JUMPXEQKNIL","JUMPXEQKB",
"JUMPXEQKN","JUMPXEQKS","IDIV","IDIVK",
}do
LOP[name]=number-1
end
local LOP_HAS_AUX={}
for _,name in{
"GETGLOBAL","SETGLOBAL","GETIMPORT","GETTABLEKS","SETTABLEKS","NAMECALL","JUMPIFEQ","JUMPIFLE","JUMPIFLT",
"JUMPIFNOTEQ","JUMPIFNOTLE","JUMPIFNOTLT","NEWTABLE","SETLIST","FORGLOOP","LOADKX",
}do
LOP_HAS_AUX[LOP[name]]=true
end
local CAPTURE_VAL,CAPTURE_REF,CAPTURE_UPVAL=0,1,2
local MAX_REGISTERS=255
local ARITHMETIC_LOP={["+"]="ADD",["-"]="SUB",["*"]="MUL",["/"]="DIV",["%"]="MOD",["^"]="POW",["//"]="IDIV"}
local COMPARISON={["=="]=true,["~="]=true,["<"]=true,["<="]=true,[">"]=true,[">="]=true}
local function isMultiValue(node)
local k=node.k
return k=="Call"or k=="Method"or k=="Vararg"
end
local function analyze(main)
local fenvUsed=false
local walkExpr,walkBlock
local function declare(context,var,init)
context.slotVar[var.slot]=var
var.written=false
var.functionDepth,var.loopDepth=context.depth,context.loops
var.init=if init and init.k=="Function"then init else nil
var.initExpr=init
end
local function markWritten(context,target)
if target.k=="LocalVar"then
target.var.written=true
elseif target.k=="Upvalue"then
context.upvalueVars[target.index].written=true
end
end
local function walkFunction(node,parent)
local context={slotVar={},upvalueVars={},depth=if parent then parent.depth+1 else 0,loops=0}
for i,desc in node.upvals do
context.upvalueVars[i]=if desc.fromParentLocal then parent.slotVar[desc.index]else parent.upvalueVars[desc.index]
end
node.upvalueVars=context.upvalueVars
for _,var in node.params do
declare(context,var)
end
walkBlock(node.body,context)
end
local function walkList(list,context)
for _,node in list do
walkExpr(node,context)
end
end
walkExpr=function(node,context)
local k=node.k
if k=="Global"then
if node.name=="getfenv"or node.name=="setfenv"then
fenvUsed=true
end
elseif k=="Index"then
walkExpr(node.obj,context)
walkExpr(node.key,context)
elseif k=="Call"then
walkExpr(node.fn,context)
walkList(node.args,context)
elseif k=="Method"then
walkExpr(node.obj,context)
walkList(node.args,context)
elseif k=="Function"then
walkFunction(node,context)
elseif k=="Paren"then
walkExpr(node.inner,context)
elseif k=="Binary"then
walkExpr(node.left,context)
walkExpr(node.right,context)
elseif k=="Unary"then
walkExpr(node.operand,context)
elseif k=="Table"then
for _,item in node.items do
if item.key then
walkExpr(item.key,context)
end
walkExpr(item.value,context)
end
elseif k=="IfExpr"then
walkList(node.conds,context)
walkList(node.values,context)
walkExpr(node.elseValue,context)
elseif k=="Interpolated"then
walkList(node.exprs,context)
end
end
walkBlock=function(list,context)
for _,node in list do
local k=node.k
if k=="Local"then
walkList(node.exprs,context)
local count= #node.exprs
for i,var in node.vars do
local init=node.exprs[i]
if init and i==count and isMultiValue(init)and i< #node.vars then
init=nil
end
declare(context,var,init)
end
elseif k=="LocalFunction"then
declare(context,node.var,node.func)
walkExpr(node.func,context)
elseif k=="Assign"then
for _,target in node.targets do
walkExpr(target,context)
markWritten(context,target)
end
walkList(node.exprs,context)
elseif k=="CompoundAssign"then
walkExpr(node.target,context)
markWritten(context,node.target)
walkExpr(node.value,context)
elseif k=="CallStatement"then
walkExpr(node.call,context)
elseif k=="Do"then
walkBlock(node.body,context)
elseif k=="While"or k=="Repeat"then
if k=="While"then
walkExpr(node.cond,context)
end
context.loops+=1
walkBlock(node.body,context)
if k=="Repeat"then
walkExpr(node.cond,context)
end
context.loops-=1
elseif k=="If"then
walkList(node.conds,context)
for _,block in node.blocks do
walkBlock(block,context)
end
if node.elseBlock then
walkBlock(node.elseBlock,context)
end
elseif k=="NumericFor"then
walkExpr(node.start,context)
walkExpr(node.limit,context)
if node.step then
walkExpr(node.step,context)
end
context.loops+=1
declare(context,node.var)
walkBlock(node.body,context)
context.loops-=1
elseif k=="GenericFor"then
walkList(node.exprs,context)
context.loops+=1
for _,var in node.vars do
declare(context,var)
end
walkBlock(node.body,context)
context.loops-=1
elseif k=="Return"then
walkList(node.exprs,context)
end
end
end
walkFunction(main,nil)
return fenvUsed
end
local function compileLuau(main,chunkName:string):string
local fenvUsed=analyze(main)
local protos={}
local strings,stringIds={},{}
local varReg={}
local shareable={}
local folded={}
local function stringId(s)
local id=stringIds[s]
if id==nil then
id= #strings+1
strings[id]=s
stringIds[s]=id
end
return id
end
local function canShare(node)
local known=shareable[node]
if known~=nil then
return known
end
shareable[node]=false
if fenvUsed then
return false
end
for _,var in node.upvalueVars do
if var.written then
return false
end
if var.functionDepth~=0 or var.loopDepth~=0 then
local init=var.init
if init==nil or(init~=node and not canShare(init))then
return false
end
end
end
shareable[node]=true
return true
end
local compileFunction
compileFunction=function(node)
local code,lines={},{}
local constants,constantIds={},{}
local children={}
local line=if node.line and node.line>0 then node.line else 1
local freeReg,maxStack=0,0
local localTop=0
local active,activeCount={},0
local loops={}
local upvalueVars=node.upvalueVars
local function fail(message)
error(format("%s:%d: %s",chunkName,line,message),0)
end
local function emit(word)
local n= #code+1
code[n]=word
lines[n]=line
return n
end
local function emitABC(op,a,b,c)
return emit(bor(LOP[op],lshift(a,8),lshift(b,16),lshift(c,24)))
end
local function emitAD(op,a,d)
return emit(bor(LOP[op],lshift(a,8),lshift(band(d,0xffff),16)))
end
local function constant(key,tag,value)
local id=constantIds[key]
if id==nil then
id= #constants
constants[id+1]={tag,value}
constantIds[key]=id
end
return id
end
local stringConstantIds,numberIds={},{}
local function stringConstant(s)
local id=stringConstantIds[s]
if id==nil then
id= #constants
constants[id+1]={3,stringId(s)}
stringConstantIds[s]=id
end
return id
end
local function numberConstant(n)
if n~=n or n==0 then
return constant(if n~=n then"nan"elseif 1/n<0 then"-0"else"0",2,n)
end
local id=numberIds[n]
if id==nil then
id= #constants
constants[id+1]={2,n}
numberIds[n]=id
end
return id
end
local function allocate(count)
local reg=freeReg
freeReg+=count
if freeReg>MAX_REGISTERS then
fail(format("Out of registers when trying to allocate %d registers: exceeded limit %d",count,MAX_REGISTERS))
end
if freeReg>maxStack then
maxStack=freeReg
end
return reg
end
local jumpTargets={}
local hasLongJumps=false
local function here()
return#code+1
end
local function patch(at,target)
jumpTargets[at]=target
local offset=target-(at+1)
if offset< -32768 or offset>32767 then
hasLongJumps=true
return
end
code[at]=bor(band(code[at],0xffff),lshift(band(offset,0xffff),16))
end
local function patchAll(list,target)
for _,at in list do
patch(at,target)
end
end
local function jumpBack(op,a,target)
local at=emitAD(op,a,0)
patch(at,target)
return at
end
local function activate(var,reg)
activeCount+=1
active[activeCount]=var
varReg[var]=reg
if reg+1>localTop then
localTop=reg+1
end
end
local function openScope()
return{count=activeCount,top=localTop}
end
local function needsClose(scope)
for i=scope.count+1,activeCount do
local var=active[i]
if var.captured and var.written then
return true
end
end
return false
end
local function closeForReturn()
for i=1,activeCount do
local var=active[i]
if var.captured and var.written then
emitABC("CLOSEUPVALS",varReg[var],0,0)
return
end
end
end
local function closeScope(scope,emitClose)
if emitClose and needsClose(scope)then
emitABC("CLOSEUPVALS",scope.top,0,0)
end
activeCount,localTop=scope.count,scope.top
freeReg=localTop
end
local exprTo,exprAny,exprMulti,compileCall,condition,block,operand,importOf
local function loadNumber(n,target)
if n==math.floor(n)and n>= -32768 and n<=32767 and not(n==0 and 1/n<0)then
emitAD("LOADN",target,n)
else
local id=numberConstant(n)
if id<=32767 then
emitAD("LOADK",target,id)
else
emitAD("LOADKX",target,0)
emit(id)
end
end
end
local function loadConstant(value,target)
local kind=type(value)
if value==nil then
emitABC("LOADNIL",target,0,0)
elseif kind=="boolean"then
emitABC("LOADB",target,if value then 1 else 0,0)
elseif kind=="number"then
loadNumber(value,target)
else
local id=stringConstant(value)
if id<=32767 then
emitAD("LOADK",target,id)
else
emitAD("LOADKX",target,0)
emit(id)
end
end
end
local function constantKey(key)
if key.k=="Const"then
local value=key.value
if type(value)=="string"then
return"string",stringConstant(value)
elseif type(value)=="number"and value>=1 and value<=256 and value==math.floor(value)then
return"number",value
end
end
return nil
end
local function closure(fnNode,target)
local id=compileFunction(fnNode)
children[ #children+1]=id
if canShare(fnNode)then
emitAD("DUPCLOSURE",target,constant("c"..id,6,id))
else
emitAD("NEWCLOSURE",target,#children-1)
end
for i,desc in fnNode.upvals do
if desc.fromParentLocal then
local var=fnNode.upvalueVars[i]
emitABC("CAPTURE",if var.written then CAPTURE_REF else CAPTURE_VAL,varReg[var],0)
else
emitABC("CAPTURE",CAPTURE_UPVAL,desc.index-1,0)
end
end
end
local function concatOperands(node,list)
list[ #list+1]=node.left
local right=node.right
if right.k=="Binary"and right.op==".."then
return concatOperands(right,list)
end
list[ #list+1]=right
return list,node.line
end
local function compileTable(node,target)
local items=node.items
local hashCount,arrayCount=0,0
for _,item in items do
if item.key then
hashCount+=1
else
arrayCount+=1
end
end
local hashLog=0
while lshift(1,hashLog)<hashCount do
hashLog+=1
end
emitABC("NEWTABLE",target,if hashCount==0 then 0 else hashLog+1,0)
emit(arrayCount)
local pendingBase,pending,nextIndex=0,0,1
local function flush()
if pending>0 then
emitABC("SETLIST",target,pendingBase,pending+1)
emit(nextIndex)
nextIndex+=pending
pending=0
freeReg=pendingBase
end
end
for i,item in items do
if item.key==nil then
if pending==0 then
pendingBase=freeReg
end
if i== #items and isMultiValue(item.value)then
exprMulti(item.value,allocate(1),-1)
emitABC("SETLIST",target,pendingBase,0)
emit(nextIndex)
pending=0
freeReg=pendingBase
else
exprTo(item.value,allocate(1))
pending+=1
if pending==16 then
flush()
end
end
else
flush()
local saved=freeReg
local keyKind,keyValue=constantKey(item.key)
if keyKind=="string"then
local value=exprAny(item.value)
emitABC("SETTABLEKS",value,target,0)
emit(keyValue)
elseif keyKind=="number"then
local value=exprAny(item.value)
emitABC("SETTABLEN",value,target,keyValue-1)
else
local key=exprAny(item.key)
local value=exprAny(item.value)
emitABC("SETTABLE",value,target,key)
end
freeReg=saved
end
end
flush()
end
local function interpolated(node,target)
local parts={}
for i,s in node.strings do
parts[i]=(string.gsub(s,"%%","%%%%"))
end
local base=allocate(2)
emitAD("LOADK",base,stringConstant(table.concat(parts,"%*")))
for _,e in node.exprs do
exprTo(e,allocate(1))
end
emitABC("NAMECALL",base,base,0)
emit(stringConstant("format"))
emitABC("CALL",base,#node.exprs+2,2)
if target~=base then
emitABC("MOVE",target,base,0)
end
end
local function constantOf(node)
local known=folded[node]
if known~=nil then
return known[1],known[2]
end
local ok,value=false,nil
local k=node.k
if k=="Const"then
ok,value=true,node.value
elseif k=="Paren"then
ok,value=constantOf(node.inner)
elseif k=="LocalVar"then
local var=node.var
if not var.written and var.initExpr and not isMultiValue(var.initExpr)then
folded[node]={false}
ok,value=constantOf(var.initExpr)
end
elseif k=="Unary"then
local isConstant,operandValue=constantOf(node.operand)
if isConstant then
if node.op=="not"then
ok,value=true,not operandValue
elseif node.op=="-"and type(operandValue)=="number"then
ok,value=true,-operandValue
end
end
elseif k=="Binary"then
local op=node.op
if op==".."or ARITHMETIC_LOP[op]then
local leftConstant,left=constantOf(node.left)
if leftConstant then
local rightConstant,right=constantOf(node.right)
if rightConstant then
if op==".."then
if type(left)=="string"and type(right)=="string"then
ok,value=true,left..right
end
elseif type(left)=="number"and type(right)=="number"then
ok=true
if op=="+"then
value=left+right
elseif op=="-"then
value=left-right
elseif op=="*"then
value=left*right
elseif op=="/"then
value=left/right
elseif op=="%"then
value=left%right
elseif op=="^"then
value=left^right
else
value=left//right
end
end
end
end
end
end
folded[node]={ok,value}
return ok,value
end
function importOf(node)
if fenvUsed then
return nil
end
local names={}
while node.k=="Index"do
local key=node.key
if key.k~="Const"or type(key.value)~="string"then
return nil
end
table.insert(names,1,key.value)
node=node.obj
end
if node.k~="Global"or#names>2 then
return nil
end
table.insert(names,1,node.name)
local path=lshift(#names,30)
local key="i"
for i,name in names do
local id=stringConstant(name)
if id>=1024 then
return nil
end
path=bor(path,lshift(id,20-(i-1)*10))
key..="."..name
end
local id=constant(key,4,path)
if id>32767 then
return nil
end
return id,path
end
exprTo=function(node,target)
local k=node.k
local saved=freeReg
if k~="Const"and(k=="LocalVar"or k=="Binary"or k=="Unary"or k=="Paren")then
local isConstant,value=constantOf(node)
if isConstant then
loadConstant(value,target)
return
end
end
if k=="Const"then
loadConstant(node.value,target)
elseif k=="LocalVar"then
local reg=varReg[node.var]
if reg~=target then
emitABC("MOVE",target,reg,0)
end
elseif k=="Upvalue"then
emitABC("GETUPVAL",target,node.index-1,0)
elseif k=="Global"then
local id,path=importOf(node)
if id then
emitAD("GETIMPORT",target,id)
emit(path)
else
emitABC("GETGLOBAL",target,0,0)
emit(stringConstant(node.name))
end
elseif k=="Vararg"then
emitABC("GETVARARGS",target,2,0)
elseif k=="Index"and importOf(node)then
local id,path=importOf(node)
line=node.line or line
emitAD("GETIMPORT",target,id)
emit(path)
elseif k=="Index"then
local obj=operand(node.obj,target)
local keyKind,keyValue=constantKey(node.key)
if keyKind==nil then
local key=exprAny(node.key)
line=node.line or line
emitABC("GETTABLE",target,obj,key)
else
line=node.line or line
if keyKind=="string"then
emitABC("GETTABLEKS",target,obj,0)
emit(keyValue)
else
emitABC("GETTABLEN",target,obj,keyValue-1)
end
end
elseif k=="Call"or k=="Method"or k=="Interpolated"then
local onTop=target>=localTop and target==freeReg-1
if k=="Interpolated"then
if onTop then
freeReg=target
end
interpolated(node,target)
else
local base=compileCall(node,1,if onTop then target else nil)
if base~=target then
emitABC("MOVE",target,base,0)
end
end
elseif k=="Function"then
closure(node,target)
elseif k=="Paren"then
exprTo(node.inner,target)
elseif k=="Binary"then
local op=node.op
if op=="and"or op=="or"then
exprTo(node.left,target)
local skip=emitAD(if op=="and"then"JUMPIFNOT"else"JUMPIF",target,0)
exprTo(node.right,target)
patch(skip,here())
elseif op==".."then
local operands,lastLine=concatOperands(node,{})
local function join(from,into)
local count= #operands-from+1
local room=MAX_REGISTERS-freeReg-8
local direct=if count<=room then count else math.max(room-1,1)
local base=allocate(direct+(if direct<count then 1 else 0))
for i=0,direct-1 do
exprTo(operands[from+i],base+i)
end
local last=base+direct-1
if direct<count then
last+=1
join(from+direct,last)
end
line=lastLine or line
emitABC("CONCAT",into,base,last)
end
join(1,target)
elseif COMPARISON[op]then
local jumps=condition(node,true)
emitABC("LOADB",target,0,1)
patchAll(jumps,here())
emitABC("LOADB",target,1,0)
else
local left=operand(node.left,target)
local right=node.right
local id=if right.k=="Const"and type(right.value)=="number"then numberConstant(right.value)else nil
if id and id<=255 then
line=node.line or line
emitABC(ARITHMETIC_LOP[op].."K",target,left,id)
else
local rightReg=exprAny(right)
line=node.line or line
emitABC(ARITHMETIC_LOP[op],target,left,rightReg)
end
end
elseif k=="Unary"then
local value=operand(node.operand,target)
line=node.line or line
emitABC(if node.op=="not"then"NOT"elseif node.op=="-"then"MINUS"else"LENGTH",target,value,0)
elseif k=="Table"then
compileTable(node,target)
elseif k=="IfExpr"then
local exits={}
for i,cond in node.conds do
local otherwise=condition(cond,false)
exprTo(node.values[i],target)
exits[ #exits+1]=emitAD("JUMP",0,0)
patchAll(otherwise,here())
end
exprTo(node.elseValue,target)
patchAll(exits,here())
else
error("cannot compile "..tostring(k))
end
freeReg=saved
end
operand=function(node,target)
if node.k=="LocalVar"then
return varReg[node.var]
elseif target>=localTop then
exprTo(node,target)
return target
end
return exprAny(node)
end
exprAny=function(node)
if node.k=="LocalVar"then
return varReg[node.var]
end
local reg=allocate(1)
exprTo(node,reg)
freeReg=reg+1
return reg
end
exprMulti=function(node,target,count)
local k=node.k
if k=="Call"or k=="Method"then
compileCall(node,count,target)
elseif k=="Vararg"then
emitABC("GETVARARGS",target,count+1,0)
else
exprTo(node,target)
for i=1,count-1 do
emitABC("LOADNIL",target+i,0,0)
end
end
if count>0 then
freeReg=target+count
if freeReg>maxStack then
maxStack=freeReg
end
end
end
local function exprList(exprs,base,want)
freeReg=base
local count= #exprs
for i,e in exprs do
if i==count and isMultiValue(e)then
local needed=if want<0 then-1 else math.max(want-(i-1),0)
exprMulti(e,allocate(1),needed)
if needed>=0 then
freeReg=base+math.max(want,i-1+needed)
end
return
end
exprTo(e,allocate(1))
end
for i=count,want-1 do
emitABC("LOADNIL",allocate(1),0,0)
end
end
compileCall=function(node,results,base)
if base==nil then
base=freeReg
end
freeReg=base
allocate(1)
local isMethod=node.k=="Method"
local objReg
if isMethod then
allocate(1)
if node.obj.k=="LocalVar"then
objReg=varReg[node.obj.var]
else
objReg=base+1
exprTo(node.obj,objReg)
end
else
exprTo(node.fn,base)
end
local args=node.args
local argCount= #args+(if isMethod then 1 else 0)
for i,arg in args do
if i== #args and isMultiValue(arg)then
exprMulti(arg,allocate(1),-1)
argCount= -1
else
exprTo(arg,allocate(1))
end
end
line=node.line or line
if isMethod then
emitABC("NAMECALL",base,objReg,0)
emit(stringConstant(node.name))
end
emitABC("CALL",base,argCount+1,results+1)
freeReg=base+math.max(results,0)
return base
end
condition=function(node,when)
local k=node.k
if k=="Paren"then
return condition(node.inner,when)
elseif k=="Const"then
if(node.value~=nil and node.value~=false)==when then
return{emitAD("JUMP",0,0)}
end
return{}
elseif k=="Unary"and node.op=="not"then
return condition(node.operand,not when)
elseif k=="Binary"then
local op=node.op
if op=="and"or op=="or"then
if(op=="and")~=when then
local jumps=condition(node.left,when)
for _,at in condition(node.right,when)do
jumps[ #jumps+1]=at
end
return jumps
end
local skip=condition(node.left,not when)
local jumps=condition(node.right,when)
patchAll(skip,here())
return jumps
elseif COMPARISON[op]then
local saved=freeReg
local left=exprAny(node.left)
local right=exprAny(node.right)
freeReg=saved
if op==">"or op==">="then
left,right=right,left
op=if op==">"then"<"else"<="
end
local name
if op=="=="or op=="~="then
name=if(op=="==")==when then"JUMPIFEQ"else"JUMPIFNOTEQ"
elseif op=="<"then
name=if when then"JUMPIFLT"else"JUMPIFNOTLT"
else
name=if when then"JUMPIFLE"else"JUMPIFNOTLE"
end
line=node.line or line
local at=emitAD(name,left,0)
emit(right)
return{at}
end
end
local saved=freeReg
local reg=exprAny(node)
freeReg=saved
return{emitAD(if when then"JUMPIF"else"JUMPIFNOT",reg,0)}
end
local function lvalue(target,assigned)
local function part(node)
if assigned and node.k=="LocalVar"and assigned[node.var]then
local reg=allocate(1)
emitABC("MOVE",reg,varReg[node.var],0)
return reg
end
return exprAny(node)
end
local k=target.k
if k=="LocalVar"then
return{kind="local",reg=varReg[target.var]}
elseif k=="Upvalue"then
return{kind="upvalue",index=target.index-1}
elseif k=="Global"then
return{kind="global",id=stringConstant(target.name)}
end
local obj=part(target.obj)
local keyKind,keyValue=constantKey(target.key)
if keyKind=="string"then
return{kind="field",obj=obj,id=keyValue,line=target.line}
elseif keyKind=="number"then
return{kind="number",obj=obj,n=keyValue,line=target.line}
end
return{kind="index",obj=obj,key=part(target.key),line=target.line}
end
local function store(place,value)
local kind=place.kind
if kind=="local"then
if place.reg~=value then
emitABC("MOVE",place.reg,value,0)
end
elseif kind=="upvalue"then
emitABC("SETUPVAL",value,place.index,0)
elseif kind=="global"then
emitABC("SETGLOBAL",value,0,0)
emit(place.id)
else
line=place.line or line
if kind=="field"then
emitABC("SETTABLEKS",value,place.obj,0)
emit(place.id)
elseif kind=="number"then
emitABC("SETTABLEN",value,place.obj,place.n-1)
else
emitABC("SETTABLE",value,place.obj,place.key)
end
end
end
local function load(place,target)
local kind=place.kind
if kind=="upvalue"then
emitABC("GETUPVAL",target,place.index,0)
elseif kind=="global"then
emitABC("GETGLOBAL",target,0,0)
emit(place.id)
else
line=place.line or line
if kind=="field"then
emitABC("GETTABLEKS",target,place.obj,0)
emit(place.id)
elseif kind=="number"then
emitABC("GETTABLEN",target,place.obj,place.n-1)
else
emitABC("GETTABLE",target,place.obj,place.key)
end
end
end
local function writesLast(node)
local k=node.k
if k=="Paren"then
return writesLast(node.inner)
elseif k=="Binary"then
return node.op~="and"and node.op~="or"
end
return k~="Table"and k~="IfExpr"
end
local function breakOrContinue(isBreak)
local loop=loops[ #loops]
if needsClose(loop.scope)then
emitABC("CLOSEUPVALS",loop.scope.top,0,0)
end
local at=emitAD("JUMP",0,0)
local list=if isBreak then loop.breaks else loop.continues
list[ #list+1]=at
end
local function statement(node)
local k=node.k
line=node.line or line
if k=="Local"then
local vars=node.vars
local base=freeReg
if#node.exprs==0 then
for i=1,#vars do
emitABC("LOADNIL",allocate(1),0,0)
end
else
exprList(node.exprs,base,#vars)
end
for i,var in vars do
activate(var,base+i-1)
end
freeReg=localTop
elseif k=="LocalFunction"then
local reg=allocate(1)
activate(node.var,reg)
closure(node.func,reg)
elseif k=="Assign"then
local targets,exprs=node.targets,node.exprs
if#targets==1 and#exprs==1 then
local target,value=targets[1],exprs[1]
if target.k=="LocalVar"and writesLast(value)then
exprTo(value,varReg[target.var])
else
local place=lvalue(target)
store(place,exprAny(value))
end
else
local assigned={}
for _,target in targets do
if target.k=="LocalVar"then
assigned[target.var]=true
end
end
local places={}
for i,target in targets do
places[i]=lvalue(target,assigned)
end
local base=freeReg
exprList(exprs,base,#targets)
line=node.line or line
for i,place in places do
store(place,base+i-1)
end
end
elseif k=="CompoundAssign"then
local place=lvalue(node.target)
local current
if place.kind=="local"then
current=place.reg
else
current=allocate(1)
load(place,current)
end
local op=node.op
if op==".."then
local base=allocate(2)
emitABC("MOVE",base,current,0)
exprTo(node.value,base+1)
line=node.line or line
emitABC("CONCAT",current,base,base+1)
else
local value=node.value
local id=if value.k=="Const"and type(value.value)=="number"then numberConstant(value.value)else nil
if id and id<=255 then
line=node.line or line
emitABC(ARITHMETIC_LOP[op].."K",current,current,id)
else
local valueReg=exprAny(value)
line=node.line or line
emitABC(ARITHMETIC_LOP[op],current,current,valueReg)
end
end
if place.kind~="local"then
store(place,current)
end
elseif k=="CallStatement"then
compileCall(node.call,0)
elseif k=="Do"then
block(node.body)
elseif k=="If"then
local exits={}
local count= #node.conds
for i,cond in node.conds do
local otherwise=condition(cond,false)
block(node.blocks[i])
if i<count or node.elseBlock then
exits[ #exits+1]=emitAD("JUMP",0,0)
end
patchAll(otherwise,here())
end
if node.elseBlock then
block(node.elseBlock)
end
patchAll(exits,here())
elseif k=="While"then
local start=here()
local exit=condition(node.cond,false)
local scope=openScope()
local loop={scope=scope,breaks={},continues={}}
loops[ #loops+1]=loop
for _,s in node.body do
statement(s)
freeReg=localTop
end
loops[ #loops]=nil
patchAll(loop.continues,here())
closeScope(scope,true)
jumpBack("JUMPBACK",0,start)
patchAll(exit,here())
patchAll(loop.breaks,here())
elseif k=="Repeat"then
local start=here()
local scope=openScope()
local loop={scope=scope,breaks={},continues={}}
loops[ #loops+1]=loop
for _,s in node.body do
statement(s)
freeReg=localTop
end
loops[ #loops]=nil
patchAll(loop.continues,here())
local close=needsClose(scope)
local exit=condition(node.cond,true)
if close then
emitABC("CLOSEUPVALS",scope.top,0,0)
end
jumpBack("JUMPBACK",0,start)
patchAll(exit,here())
closeScope(scope,true)
patchAll(loop.breaks,here())
elseif k=="NumericFor"then
local base=allocate(3)
exprTo(node.start,base+2)
exprTo(node.limit,base)
if node.step then
exprTo(node.step,base+1)
else
emitAD("LOADN",base+1,1)
end
line=node.line or line
local prep=emitAD("FORNPREP",base,0)
local outer=openScope()
localTop=base+3
local scope=openScope()
local body=here()
local var=node.var
if var.written then
local copy=allocate(1)
emitABC("MOVE",copy,base+2,0)
activate(var,copy)
else
activate(var,base+2)
end
local loop={scope=scope,breaks={},continues={}}
loops[ #loops+1]=loop
for _,s in node.body do
statement(s)
freeReg=localTop
end
loops[ #loops]=nil
patchAll(loop.continues,here())
closeScope(scope,true)
line=node.line or line
jumpBack("FORNLOOP",base,body)
patch(prep,here())
patchAll(loop.breaks,here())
closeScope(outer,false)
elseif k=="GenericFor"then
local base=freeReg
exprList(node.exprs,base,3)
freeReg=base+3
line=node.line or line
local prep=emitAD("FORGPREP",base,0)
local outer=openScope()
localTop=base+3
local scope=openScope()
local varCount= #node.vars
local first=allocate(math.max(varCount,2))
for i,var in node.vars do
activate(var,first+i-1)
end
localTop=first+math.max(varCount,2)
local body=here()
local loop={scope=scope,breaks={},continues={}}
loops[ #loops+1]=loop
for _,s in node.body do
statement(s)
freeReg=localTop
end
loops[ #loops]=nil
patchAll(loop.continues,here())
closeScope(scope,true)
patch(prep,here())
line=node.line or line
jumpBack("FORGLOOP",base,body)
emit(varCount)
patchAll(loop.breaks,here())
closeScope(outer,false)
elseif k=="Return"then
local exprs=node.exprs
local count= #exprs
if count==0 then
closeForReturn()
emitABC("RETURN",0,1,0)
elseif count==1 and not isMultiValue(exprs[1])then
local reg=exprAny(exprs[1])
closeForReturn()
emitABC("RETURN",reg,2,0)
else
local base=freeReg
exprList(exprs,base,-1)
line=node.line or line
closeForReturn()
emitABC("RETURN",base,if isMultiValue(exprs[count])then 0 else count+1,0)
end
elseif k=="Break"then
breakOrContinue(true)
elseif k=="Continue"then
breakOrContinue(false)
else
error("cannot compile "..tostring(k))
end
end
block=function(list)
local scope=openScope()
for _,s in list do
statement(s)
freeReg=localTop
end
closeScope(scope,true)
end
local params=node.params
for i,var in params do
activate(var,allocate(1))
end
if node.isVararg then
emitABC("PREPVARARGS",#params,0,0)
end
for _,s in node.body do
statement(s)
freeReg=localTop
end
closeForReturn()
emitABC("RETURN",0,1,0)
if hasLongJumps then
local long={}
local function wordsOf(op)
return if LOP_HAS_AUX[op]then 2 else 1
end
local function fits(offset)
return offset>= -32768 and offset<=32767
end
local newIndex={}
while true do
local shift=0
local i=1
while i<= #code do
local op=band(code[i],255)
local width=wordsOf(op)
for w=0,width-1 do
newIndex[i+w]=i+w+shift
end
if long[i]and op~=LOP.JUMP and op~=LOP.JUMPBACK then
shift+=2
end
i+=width
end
newIndex[ #code+1]= #code+1+shift
local grew=false
for at,target in jumpTargets do
if not long[at]and not fits(newIndex[target]-(newIndex[at]+1))then
long[at]=true
grew=true
end
end
if not grew then
break
end
end
local newCode,newLines={},{}
local function put(word,wordLine)
newCode[ #newCode+1]=word
newLines[ #newLines+1]=wordLine
end
local i=1
while i<= #code do
local word,op=code[i],band(code[i],255)
local target=jumpTargets[i]
local width=wordsOf(op)
if target and long[i]and(op==LOP.JUMP or op==LOP.JUMPBACK)then
local at= #newCode+1
put(bor(LOP.JUMPX,lshift(band(newIndex[target]-(at+1),0xffffff),8)),lines[i])
elseif target and long[i]then
local at= #newCode+1
put(bor(band(word,0xffff),lshift(width,16)),lines[i])
if width==2 then
put(code[i+1],lines[i])
end
put(bor(LOP.JUMP,lshift(1,16)),lines[i])
local jumpx= #newCode+1
put(bor(LOP.JUMPX,lshift(band(newIndex[target]-(jumpx+1),0xffffff),8)),lines[i])
assert(jumpx==at+width+1)
else
local at= #newCode+1
if target then
word=bor(band(word,0xffff),lshift(band(newIndex[target]-(at+1),0xffff),16))
end
put(word,lines[i])
if width==2 then
put(code[i+1],lines[i+1])
end
end
i+=width
end
code,lines=newCode,newLines
end
local name=node.name
if name=="main chunk"then
name=nil
elseif name then
name=string.match(name,"[^.:]+$")
end
local id= #protos
protos[id+1]={
maxStack=maxStack,
numParams= #params,
numUpvalues= #node.upvals,
isVararg=node.isVararg,
code=code,
lines=lines,
constants=constants,
children=children,
lineDefined=if node.line and node.line>0 then node.line else 1,
name=if name then stringId(name)else 0,
}
return id
end
local mainId=compileFunction(main)
local out,size=buffer.create(4096),0
local function reserve(count)
local capacity=buffer.len(out)
if size+count>capacity then
repeat
capacity*=2
until size+count<=capacity
local grown=buffer.create(capacity)
buffer.copy(grown,0,out,0,size)
out=grown
end
end
local function byte(n)
reserve(1)
buffer.writeu8(out,size,n)
size+=1
end
local function varint(n)
reserve(5)
repeat
local low=n%128
n=(n-low)/128
buffer.writeu8(out,size,if n>0 then low+128 else low)
size+=1
until n==0
end
local function u32(n)
reserve(4)
buffer.writeu32(out,size,n)
size+=4
end
local function text(s)
reserve(#s)
buffer.writestring(out,size,s)
size+= #s
end
local function writeLines(lines)
local count= #lines
local span=lshift(1,24)
local offset=1
while offset<=count do
local low,high=lines[offset],lines[offset]
local nextIndex=offset
while nextIndex<=count and nextIndex<offset+span do
low,high=math.min(low,lines[nextIndex]),math.max(high,lines[nextIndex])
if high-low>255 then
break
end
nextIndex+=1
end
if nextIndex<=count and nextIndex-offset<span then
local length=nextIndex-offset
local log=0
while lshift(1,log+1)<=length do
log+=1
end
span=lshift(1,log)
end
offset+=span
end
local gapLog=0
while lshift(1,gapLog)<span do
gapLog+=1
end
local baselines={}
for start=1,count,span do
local low=lines[start]
for i=start,math.min(start+span-1,count)do
low=math.min(low,lines[i])
end
baselines[ #baselines+1]=low
end
byte(gapLog)
local last=0
for i=1,count do
local delta=lines[i]-baselines[rshift(i-1,gapLog)+1]
byte(band(delta-last,255))
last=delta
end
local lastLine=0
for _,baseline in baselines do
reserve(4)
buffer.writei32(out,size,baseline-lastLine)
size+=4
lastLine=baseline
end
end
byte(LBC_VERSION)
byte(LBC_TYPES_VERSION)
varint(#strings)
for _,s in strings do
varint(#s)
text(s)
end
varint(#protos)
for _,p in protos do
byte(p.maxStack)
byte(p.numParams)
byte(p.numUpvalues)
byte(if p.isVararg then 1 else 0)
byte(0)
varint(0)
varint(#p.code)
for _,word in p.code do
u32(word)
end
varint(#p.constants)
for _,c in p.constants do
local tag,value=c[1],c[2]
byte(tag)
if tag==2 then
reserve(8)
buffer.writef64(out,size,value)
size+=8
elseif tag==4 then
u32(value)
else
varint(value)
end
end
varint(#p.children)
for _,child in p.children do
varint(child)
end
varint(p.lineDefined)
varint(p.name)
byte(1)
writeLines(p.lines)
byte(0)
end
varint(mainId)
return buffer.readstring(out,0,size)
end
local function chunkId(name:string):string
local first=string.sub(name,1,1)
if first=="="or first=="@"then
return string.sub(name,2)
end
local line=string.match(name,"^[^\r\n]*")
if#line>241 then
line=string.sub(line,1,241)
end
return'[string "'..line..(if#line< #name then'..."]'else'"]')
end
local LumenVM=(function()
local LumenVM={}
local band,rshift=bit32.band,bit32.rshift
local pack,unpack,move,create,clone=table.pack,table.unpack,table.move,table.create,table.clone
local select,type,typeof,tonumber,error,xpcall,next=
select,type,typeof,tonumber,error,xpcall,next
local getmetatable,setmetatable,rawget,rawset=getmetatable,setmetatable,rawget,rawset
local format,sub,find,match=string.format,string.sub,string.find,string.match
local info=debug.info
local readu8,readu32,readi32,readf32,readf64,readstring=
buffer.readu8,buffer.readu32,buffer.readi32,buffer.readf32,buffer.readf64,buffer.readstring
local MIN_VERSION,MAX_VERSION=3,14
local R=5
local makeVector=if vector and vector.create then vector.create elseif Vector3 then Vector3.new else nil
local OP_NAMES={
"NOP","BREAK","LOADNIL","LOADB","LOADN","LOADK","MOVE","GETGLOBAL","SETGLOBAL",
"GETUPVAL","SETUPVAL","CLOSEUPVALS","GETIMPORT","GETTABLE","SETTABLE","GETTABLEKS",
"SETTABLEKS","GETTABLEN","SETTABLEN","NEWCLOSURE","NAMECALL","CALL","RETURN","JUMP",
"JUMPBACK","JUMPIF","JUMPIFNOT","JUMPIFEQ","JUMPIFLE","JUMPIFLT","JUMPIFNOTEQ",
"JUMPIFNOTLE","JUMPIFNOTLT","ADD","SUB","MUL","DIV","MOD","POW","ADDK","SUBK",
"MULK","DIVK","MODK","POWK","AND","OR","ANDK","ORK","CONCAT","NOT","MINUS",
"LENGTH","NEWTABLE","DUPTABLE","SETLIST","FORNPREP","FORNLOOP","FORGLOOP",
"FORGPREP_INEXT","FASTCALL3","FORGPREP_NEXT","NATIVECALL","GETVARARGS","DUPCLOSURE",
"PREPVARARGS","LOADKX","JUMPX","FASTCALL","COVERAGE","CAPTURE","SUBRK","DIVRK",
"FASTCALL1","FASTCALL2","FASTCALL2K","FORGPREP","JUMPXEQKNIL","JUMPXEQKB",
"JUMPXEQKN","JUMPXEQKS","IDIV","IDIVK","GETUDATAKS","SETUDATAKS","NAMECALLUDATA",
"NEWCLASSMEMBER","CALLFB","CMPPROTO","FASTPCALL",
}
local OP={}
for i,name in OP_NAMES do
OP[name]=i-1
end
local HAS_AUX={}
for _,name in{
"GETGLOBAL","SETGLOBAL","GETIMPORT","GETTABLEKS","SETTABLEKS","NAMECALL","JUMPIFEQ",
"JUMPIFLE","JUMPIFLT","JUMPIFNOTEQ","JUMPIFNOTLE","JUMPIFNOTLT","NEWTABLE","SETLIST",
"FORGLOOP","LOADKX","FASTCALL2","FASTCALL2K","FASTCALL3","JUMPXEQKNIL","JUMPXEQKB",
"JUMPXEQKN","JUMPXEQKS","GETUDATAKS","SETUDATAKS","NAMECALLUDATA","NEWCLASSMEMBER",
"CALLFB","CMPPROTO",
}do
HAS_AUX[OP[name]]=true
end
local CAPTURE_VAL,CAPTURE_REF,CAPTURE_UPVAL=0,1,2
local function sizedTable(arrayCount,hashCount)
local t=create(arrayCount)
for i=1,arrayCount do
t[i]=true
end
if hashCount>0 then
local size=1
while size<hashCount do
size*=2
end
for i=1,size do
t[i+0.5]=true
end
end
table.clear(t)
return t
end
local function chunkId(name:string):string
local first=sub(name,1,1)
if first=="="or first=="@"then
return sub(name,2)
end
local line=match(name,"^[^\r\n]*")
if#line>241 then
line=sub(line,1,241)
end
return'[string "'..line..(if#line< #name then'..."]'else'"]')
end
local function readBytecode(data:string,chunk:string)
local buf=buffer.fromstring(data)
local size=buffer.len(buf)
local pos=0
local function u8()
local v=readu8(buf,pos)
pos+=1
return v
end
local function varint()
local result,scale=0,1
while true do
local b=readu8(buf,pos)
pos+=1
result+=band(b,127)*scale
if b<128 then
return result
end
scale*=128
end
end
if size==0 then
error("empty bytecode",0)
end
local version=u8()
if version==0 then
return nil,chunk..readstring(buf,1,size-1)
end
if version<MIN_VERSION or version>MAX_VERSION then
error(format("bytecode version mismatch (expected [%d..%d], got %d)",MIN_VERSION,MAX_VERSION,version),0)
end
local typesVersion=0
if version>=4 then
typesVersion=u8()
if typesVersion<1 or typesVersion>3 then
error(format("bytecode type version mismatch (expected [1..3], got %d)",typesVersion),0)
end
end
local strings=create(0)
for i=1,varint()do
local length=varint()
strings[i]=readstring(buf,pos,length)
pos+=length
end
local function str()
local id=varint()
if id==0 then
return nil
end
local s=strings[id]
if s==nil then
error("string index out of range",0)
end
return s
end
if typesVersion==3 then
local index=u8()
while index~=0 do
str()
index=u8()
end
end
local protos={}
local protoCount=varint()
for id=1,protoCount do
local protoSize=if version>=12 then varint()else 0
local protoStart=pos
local p={
chunk=chunk,
maxStack=u8(),
numParams=u8(),
nups=u8(),
isVararg=u8()~=0,
upMutable={},
}
if version>=4 then
u8()
if typesVersion>=1 then
pos+=varint()
end
end
local codeSize=varint()
local code=create(codeSize)
for i=1,codeSize do
code[i]=readu32(buf,pos)
pos+=4
end
p.code=code
local kCount=varint()
local k=create(kCount)
p.k=k
for i=1,kCount do
local tag=u8()
if tag==0 then
elseif tag==1 then
k[i]=u8()~=0
elseif tag==2 then
k[i]=readf64(buf,pos)
pos+=8
elseif tag==3 then
k[i]=str()
elseif tag==4 then
pos+=4
elseif tag==5 or tag==8 then
local count=varint()
local template=sizedTable(0,count)
local pending={}
for _=1,count do
local key=k[varint()+1]
local value=0
if tag==8 then
local ki=readi32(buf,pos)
pos+=4
if ki>=0 then
value=k[ki+1]
if value==nil then
value=0
pending[ #pending+1]=key
end
end
end
if key==nil then
error("table template key is nil",0)
end
template[key]=value
end
for _,key in pending do
template[key]=nil
end
k[i]=template
elseif tag==6 then
local fid=varint()+1
local child=protos[fid]
if child==nil then
error("closure constant refers to an unknown function",0)
end
k[i]=child
elseif tag==7 then
local x,y,z=readf32(buf,pos),readf32(buf,pos+4),readf32(buf,pos+8)
pos+=16
k[i]=if makeVector then makeVector(x,y,z)else nil
elseif tag==11 then
local x,y,z=readf64(buf,pos),readf64(buf,pos+8),readf64(buf,pos+16)
pos+=32
k[i]=if makeVector then makeVector(x,y,z)else nil
else
error(format("unsupported constant type %d",tag),0)
end
end
local childCount=varint()
local children=create(childCount)
for i=1,childCount do
local child=protos[varint()+1]
if child==nil then
error("child function index out of range",0)
end
children[i]=child
end
p.protos=children
p.lineDefined=varint()
p.name=str()
if u8()~=0 then
local gapLog2=u8()
local deltas=create(codeSize)
local last=0
for i=1,codeSize do
last=(last+u8())%256
deltas[i]=last
end
local intervals=rshift(codeSize-1,gapLog2)+1
local absolute=create(intervals)
local line=0
for i=1,intervals do
line+=readi32(buf,pos)
pos+=4
absolute[i]=line
end
local lines=create(codeSize)
for i=1,codeSize do
lines[i]=absolute[rshift(i-1,gapLog2)+1]+deltas[i]
end
p.lines=lines
end
if version>=12 then
pos=protoStart+protoSize
else
if u8()~=0 then
for _=1,varint()do
str()
varint()
varint()
u8()
end
for _=1,varint()do
str()
end
end
if version>=11 then
for _=1,varint()do
u8()
varint()
end
end
end
protos[id]=p
end
local main=protos[varint()+1]
if main==nil then
error("main function index out of range",0)
end
if pos>size then
error("truncated bytecode",0)
end
for _,p in protos do
local code,i,n=p.code,1,#p.code
while i<=n do
local op=band(code[i],255)
if OP_NAMES[op+1]==nil or op==OP.NATIVECALL or op==OP.NEWCLASSMEMBER then
error(format("unsupported opcode %d",op),0)
end
i+=if HAS_AUX[op]then 2 else 1
end
end
return main
end
local SITES=setmetatable({},{__mode="k"})
local MODULE_SOURCE=info(1,"s")
local CALLEE=nil
local lastErrorLine=nil
local SITE_LINES,siteLineCount={},0
local function siteLine(site)
local line=SITE_LINES[site]
if line==nil then
line=tonumber(match(site,":(%d+)$"))or-1
if siteLineCount>=50000 then
table.clear(SITE_LINES)
siteLineCount=0
end
SITE_LINES[site]=line
siteLineCount+=1
end
return line
end
local DEAD_FRAMES=setmetatable({},{__mode="k"})
local noteFatalError
local function locateError(message)
CALLEE=nil
noteFatalError()
if type(message)~="string"or sub(message,1,#MODULE_SOURCE+1)~=MODULE_SOURCE..":"then
return message
end
local level=2
while true do
local fn=info(level,"f")
if fn==nil then
return message
end
local site=SITES[fn]
if site then
local _,prefixEnd=find(message,"^:%d+: ",#MODULE_SOURCE+1)
if not prefixEnd then
return message
end
lastErrorLine=siteLine(site)
return site..": "..sub(message,prefixEnd+1)
end
level+=1
end
end
local function finish(ok,...)
if ok then
return...
end
error((...),0)
end
local ENV_SENTINEL,INFO_SENTINEL={},{}
local translate,buildRegions
local function newFunction(p,cl)
local ops=p.ops or translate(p)
local frame=p.frame
local numParams,isVararg=p.numParams,p.isVararg
local envIndex=p.nups+1
local entry
entry=function(...)
if CALLEE==entry or SITES[info(2,"f")]then
CALLEE=nil
local s=clone(frame)
s[1]=cl
if numParams==1 then
s[5]= ...
elseif numParams==2 then
s[5],s[6]= ...
elseif numParams==3 then
s[5],s[6],s[7]= ...
elseif numParams>3 then
move({...},1,numParams,R,s)
end
if isVararg then
s[2]=pack(select(numParams+1,...))
end
local pc=1
repeat
pc=ops[pc](s)
until pc<0
pc= -pc
local last=s[3]
if pc==last then
return s[pc]
end
return unpack(s,pc,last)
end
if(...)==INFO_SENTINEL then
return p.name or"",if p.lineDefined>0 then p.lineDefined else 1,numParams,isVararg,p.chunk
end
if(...)==ENV_SENTINEL then
local _,newEnv= ...
if newEnv~=nil then
cl[envIndex]=newEnv
end
return cl[envIndex]
end
CALLEE=entry
return finish(xpcall(entry,locateError,...))
end
return entry
end
local ENTRY_LINE=info(newFunction({ops={},frame={},numParams=0,isVararg=false,nups=0},{}),"l")
local KIND_OTHER,KIND_ENTRY,KIND_FINISH=0,1,2
local FRAME_KINDS=setmetatable({},{__mode="k"})
local function frameKind(fn)
local kind=FRAME_KINDS[fn]
if kind==nil then
local source,defined=info(fn,"sl")
if source~=MODULE_SOURCE then
kind=source
elseif defined==ENTRY_LINE then
kind=KIND_ENTRY
elseif fn==finish then
kind=KIND_FINISH
else
kind=KIND_OTHER
end
FRAME_KINDS[fn]=kind
end
return kind
end
local function isScriptFunction(fn)
return type(fn)=="function"and frameKind(fn)==KIND_ENTRY
end
local function collectFrames(limit,thread,start)
local frames,count={},0
local pendingLine=nil
local unwound=false
local i=if thread then 0 else start or 3
while count<limit do
local fn=if thread then info(thread,i,"f")else info(i,"f")
if fn==nil then
break
end
local kind=frameKind(fn)
if kind==KIND_OTHER then
if pendingLine==nil then
local site=SITES[fn]
if site then
pendingLine=siteLine(site)
end
end
elseif kind==KIND_ENTRY then
count+=1
frames[count]={fn=fn,line=pendingLine or(unwound and lastErrorLine)or-1}
pendingLine,unwound=nil,false
local caller=if thread then info(thread,i+1,"f")else info(i+1,"f")
if caller==xpcall and(if thread then info(thread,i+2,"f")else info(i+2,"f"))==fn then
i+=2
end
elseif kind==KIND_FINISH then
unwound=true
else
local line,name
if thread then
line,name=info(thread,i,"ln")
else
line,name=info(i,"ln")
end
count+=1
frames[count]={host=true,fn=fn,source=kind,line=line,name=name}
end
i+=1
end
return frames,count
end
local function findFrame(level)
local count=0
local pendingLine=nil
local unwound=false
local i=3
while true do
local fn=info(i,"f")
if fn==nil then
return nil
end
local kind=frameKind(fn)
if kind==KIND_OTHER then
if pendingLine==nil then
local site=SITES[fn]
if site then
pendingLine=siteLine(site)
end
end
elseif kind==KIND_ENTRY then
count+=1
if count==level then
return fn,nil,pendingLine or(unwound and lastErrorLine)or-1,i-1
end
pendingLine,unwound=nil,false
if info(i+1,"f")==xpcall and info(i+2,"f")==fn then
i+=2
end
elseif kind==KIND_FINISH then
unwound=true
else
count+=1
if count==level then
return fn,kind,info(i,"l"),i-1
end
end
i+=1
end
end
local SCRIPT_INFO=setmetatable({},{__mode="k"})
local function scriptInfo(fn)
local known=SCRIPT_INFO[fn]
if known==nil then
known={fn(INFO_SENTINEL)}
SCRIPT_INFO[fn]=known
end
return known[1],known[2],known[3],known[4],known[5]
end
noteFatalError=function()
if info(3,"f")==error and info(4,"f")==finish then
return
end
local i=4
while true do
local fn=info(i,"f")
if fn==nil then
break
elseif fn==pcall or fn==xpcall then
local inner,outer=info(i-1,"f"),info(i+1,"f")
if not(fn==xpcall and inner==outer and frameKind(outer)==KIND_ENTRY)then
return
end
end
i+=1
end
local frames,count=collectFrames(math.huge,nil,3)
local fns=setmetatable({},{__mode="v"})
for k=1,count do
local frame=frames[k]
local fn=frame.fn
fns[k],frame.fn=fn,nil
if frame.host then
frame.arity,frame.isVararg=info(fn,"a")
else
local name,_,arity,isVararg,chunkName=scriptInfo(fn)
frame.name,frame.arity,frame.isVararg,frame.chunkName=name,arity,isVararg,chunkName
end
end
frames.fns=fns
DEAD_FRAMES[coroutine.running()]=frames
end
local function threadFrames(thread,limit)
local dead=DEAD_FRAMES[thread]
if dead and coroutine.status(thread)=="dead"then
return dead,#dead,dead.fns
end
return collectFrames(limit,thread)
end
local function positionOf(fn,source,line)
if source==nil then
local _,_,_,_,chunkName=scriptInfo(fn)
return if line>0 then chunkName..":"..line else chunkName
elseif source=="[C]"then
return nil
end
return source..":"..line
end
local function framePosition(frame)
if frame.host then
return positionOf(nil,frame.source,frame.line),frame.name
end
local name,chunkName=frame.name,frame.chunkName
if chunkName==nil then
name,_,_,_,chunkName=scriptInfo(frame.fn)
end
local line=frame.line
return if line>0 then chunkName..":"..line else chunkName,name
end
local function wholeLevel(level)
level=tonumber(level)
if level==nil or level~=level then
return nil
end
return level-level%1
end
local function frameAtLevel(level)
local fn,source=findFrame(level)
return fn,fn~=nil and source==nil
end
local function levelOf(target,name)
local level=if target==nil then 1 else tonumber(target)
if level==nil or level<0 or level~=level then
error(format("invalid argument #1 to '%s' (invalid level)",name),3)
end
return level-level%1
end
local STANDIN_BUILTINS=setmetatable({},{__mode="k"})
local function getfenvStandIn(native)
return function(target)
if type(target)=="function"then
if isScriptFunction(target)then
return target(ENV_SENTINEL)
end
target=STANDIN_BUILTINS[target]or target
if native and info(target,"s")~=MODULE_SOURCE then
return native(target)
end
error("getfenv: cannot get the environment of a function outside the script",2)
end
local level=levelOf(target,"getfenv")
if level==0 then
if native then
return native(0)
end
level=1
end
local fn,isScript=frameAtLevel(level)
if fn==nil then
error("invalid argument #1 to 'getfenv' (invalid level)",2)
elseif isScript then
return fn(ENV_SENTINEL)
elseif native then
return native(fn)
end
error("getfenv: cannot get the environment of a function outside the script",2)
end
end
local function setfenvStandIn(native)
return function(target,env)
if type(env)~="table"then
error("invalid argument #2 to 'setfenv' (table expected, got "..typeof(env)..")",2)
end
if type(target)=="function"then
if isScriptFunction(target)then
target(ENV_SENTINEL,env)
return target
end
local host=STANDIN_BUILTINS[target]or target
if native and info(host,"s")~=MODULE_SOURCE then
native(host,env)
return target
end
error("setfenv: cannot change the environment of a function outside the script",2)
end
local level=levelOf(target,"setfenv")
if level==0 then
if native then
return native(0,env)
end
error("setfenv: level 0 (the thread's environment) is outside the script",2)
end
local fn,isScript=frameAtLevel(level)
if fn==nil then
error("invalid argument #1 to 'setfenv' (invalid level)",2)
elseif isScript then
fn(ENV_SENTINEL,env)
return fn
elseif native then
return native(fn,env)
end
error("setfenv: cannot change the environment of a function outside the script",2)
end
end
local function errorStandIn(native)
return function(message,level)
level=if level==nil then 1 else wholeLevel(level)
local kind=type(message)
if level and level>0 and(kind=="string"or kind=="number")then
local fn,source,line=findFrame(level)
local position=fn and positionOf(fn,source,line)
if position then
message=position..": "..message
end
if level~=1 then
fn,source,line=findFrame(1)
end
if fn and source==nil then
lastErrorLine=line
end
end
native(message,0)
end
end
local STANDIN_NAMES=setmetatable({},{__mode="k"})
local function tracebackStandIn(native)
return function(message,level,...)
local thread,arg=nil,1
if type(message)=="thread"then
if message~=coroutine.running()then
thread=message
end
message,level,arg=level,...,2
end
if type(message)=="number"then
message=tostring(message)
elseif message~=nil and type(message)~="string"then
error(format("invalid argument #%d to 'traceback' (string expected, got %s)",arg,typeof(message)),2)
end
level=if level==nil then(if thread then 0 else 1)else wholeLevel(level)
if level==nil or level<0 then
error(format("invalid argument #%d to 'traceback' (number expected)",arg+1),2)
end
local frames,count
if thread then
frames,count=threadFrames(thread,math.huge)
level+=1
else
frames,count=collectFrames(math.huge)
end
local lines,n={},0
if message then
n=1
lines[1]=message
end
for i=math.max(level,1),count do
local frame=frames[i]
local position,name=framePosition(frame)
if position then
n+=1
lines[n]=if name~=""and name~=nil then position.." function "..name else position
end
end
lines[n+1]=""
return table.concat(lines,"\n")
end
end
local function infoStandIn(native)
local self
local function pick(option,source,line,name,fn)
if option=="s"then
return source
elseif option=="l"then
return line
elseif option=="n"then
return name
elseif option=="f"then
return fn
end
error("invalid argument #2 to 'info' (invalid option)",4)
end
local function describe(options,source,line,name,arity,isVararg,fn)
local count= #options
if count<=3 and not find(options,"a",1,true)then
local o1,o2,o3=string.byte(options,1,3)
if o1==o2 or o1==o3 or(o2~=nil and o2==o3)then
error("invalid argument #2 to 'info' (duplicate option)",3)
elseif count==1 then
return pick(options,source,line,name,fn)
elseif count==2 then
return pick(string.char(o1),source,line,name,fn),pick(string.char(o2),source,line,name,fn)
elseif count==3 then
return pick(string.char(o1),source,line,name,fn),pick(string.char(o2),source,line,name,fn),pick(string.char(o3),source,line,name,fn)
end
end
local results,n={},0
for i=1,#options do
local option=sub(options,i,i)
if find(options,option,i+1,true)then
error("invalid argument #2 to 'info' (duplicate option)",3)
end
n+=1
if option=="s"then
results[n]=source
elseif option=="l"then
results[n]=line
elseif option=="n"then
results[n]=name
elseif option=="f"then
results[n]=fn
elseif option=="a"then
results[n]=arity
n+=1
results[n]=isVararg
else
error("invalid argument #2 to 'info' (invalid option)",3)
end
end
return unpack(results,1,n)
end
self=function(target,options,...)
local thread=nil
if type(target)=="thread"then
if target~=coroutine.running()then
thread=target
end
target,options=options,...
if type(target)~="number"then
error("invalid argument #2 to 'info' (function or level expected)",2)
elseif type(options)~="string"then
error("missing argument #3 to 'info' (string expected)",2)
elseif target<0 then
error("invalid argument #2 to 'info' (level can't be negative)",2)
end
elseif type(options)~="string"then
if type(target)~="function"and type(target)~="number"then
error("invalid argument #1 to 'info' (function or level expected)",2)
end
error("missing argument #2 to 'info' (string expected)",2)
end
if type(target)=="function"then
if isScriptFunction(target)then
local name,line,arity,isVararg,source=scriptInfo(target)
return describe(options,source,line,name,arity,isVararg,target)
end
local standInFor=STANDIN_NAMES[target]
if standInFor then
return describe(options,"[C]",-1,standInFor,0,true,target)
end
return native(target,options)
elseif type(target)~="number"then
error("invalid argument #1 to 'info' (function or level expected)",2)
elseif target<0 then
error("invalid argument #1 to 'info' (level can't be negative)",2)
end
local level=wholeLevel(target)
local fn,source,line,index
if level==nil then
return
elseif thread then
local frames,_,fns=threadFrames(thread,level+1)
local frame=frames[level+1]
if frame==nil then
return
end
fn=frame.fn or(fns and fns[level+1])
local name,arity,isVararg=frame.name,frame.arity,frame.isVararg
if frame.host then
if arity==nil and fn and find(options,"a",1,true)then
arity,isVararg=info(fn,"a")
end
return describe(options,frame.source,frame.line,name,arity,isVararg,fn)
end
local chunkName=frame.chunkName
if chunkName==nil then
name,_,arity,isVararg,chunkName=scriptInfo(fn)
end
return describe(options,chunkName,frame.line,name,arity,isVararg,fn)
elseif level==0 then
return describe(options,"[C]",-1,"info",0,true,self)
else
fn,source,line,index=findFrame(level)
end
if fn==nil then
return
elseif options=="l"then
return line
elseif options=="f"then
return fn
elseif source then
local name=if find(options,"n",1,true)then info(index,"n")else nil
local arity,isVararg
if find(options,"a",1,true)then
arity,isVararg=info(fn,"a")
end
return describe(options,source,line,name,arity,isVararg,fn)
end
local name,_,arity,isVararg,chunkName=scriptInfo(fn)
return describe(options,chunkName,line,name,arity,isVararg,fn)
end
return self
end
local STANDIN_MAKERS={
getfenv=getfenvStandIn,
setfenv=setfenvStandIn,
error=errorStandIn,
traceback=tracebackStandIn,
info=infoStandIn,
}
local standIns=setmetatable({},{__mode="k"})
local function isBuiltin(value,name)
return type(value)=="function"and info(value,"s")=="[C]"and info(value,"n")==name
end
local function standInFor(name,builtin)
local standIn=standIns[builtin]
if standIn==nil then
standIn=STANDIN_MAKERS[name](builtin)
standIns[builtin]=standIn
STANDIN_NAMES[standIn]=name
STANDIN_BUILTINS[standIn]=builtin
end
return standIn
end
local ADAPTED=setmetatable({},{__mode="k"})
local function adapt(name,value)
local known=standIns[value]or ADAPTED[value]
if known~=nil then
return known
end
local kind=type(value)
if kind~="function"and kind~="table"then
return value
end
local result=value
if name=="debug"then
if kind=="table"then
local traceback,getInfo=rawget(value,"traceback"),rawget(value,"info")
local swapTraceback,swapInfo=isBuiltin(traceback,"traceback"),isBuiltin(getInfo,"info")
if swapTraceback or swapInfo then
local copy={}
for key,field in value do
copy[key]=field
end
if swapTraceback then
copy.traceback=standInFor("traceback",traceback)
end
if swapInfo then
copy.info=standInFor("info",getInfo)
end
table.freeze(copy)
standIns[value]=copy
result=copy
end
end
elseif isBuiltin(value,name)then
result=standInFor(name,value)
end
if result==value then
ADAPTED[value]=value
end
return result
end
local function adoptEnvironment(env)
if type(env)~="table"or table.isfrozen(env)then
return env
end
for _,name in{"getfenv","setfenv","error","debug"}do
local value=rawget(env,name)
if value~=nil then
local standIn=adapt(name,value)
if standIn~=value then
rawset(env,name,standIn)
end
end
end
return env
end
local function placeAll(s,at,...)
local n=select("#",...)
if n==1 then
s[at]= ...
elseif n>1 then
move({...},1,n,at,s)
end
s[3]=at+n-1
end
local function placeN(s,at,n,...)
move({...},1,n,at,s)
end
local function unsupported(name)
return function()
error("LumenVM does not support the "..name.." instruction",0)
end
end
local function auxSlot()
error("LumenVM: jumped into the middle of an instruction",0)
end
local FENV_NAMES={getfenv=true,setfenv=true,error=true,debug=true}
local function makeCall(fa,nargs,nres,nxt,pre)
local a1,a2,a3=fa+1,fa+2,fa+3
if nres==1 then
if nargs==0 then
return function(s)if pre then pre(s)end local f=s[fa]CALLEE=f s[fa]=f()return nxt end
elseif nargs==1 then
return function(s)if pre then pre(s)end local f=s[fa]CALLEE=f s[fa]=f(s[a1])return nxt end
elseif nargs==2 then
return function(s)if pre then pre(s)end local f=s[fa]CALLEE=f s[fa]=f(s[a1],s[a2])return nxt end
elseif nargs==3 then
return function(s)if pre then pre(s)end local f=s[fa]CALLEE=f s[fa]=f(s[a1],s[a2],s[a3])return nxt end
elseif nargs>0 then
local last=fa+nargs
return function(s)if pre then pre(s)end local f=s[fa]CALLEE=f s[fa]=f(unpack(s,a1,last))return nxt end
end
return function(s)if pre then pre(s)end local f=s[fa]CALLEE=f s[fa]=f(unpack(s,a1,s[3]))return nxt end
elseif nres==0 then
if nargs==0 then
return function(s)if pre then pre(s)end local f=s[fa]CALLEE=f f()return nxt end
elseif nargs==1 then
return function(s)if pre then pre(s)end local f=s[fa]CALLEE=f f(s[a1])return nxt end
elseif nargs==2 then
return function(s)if pre then pre(s)end local f=s[fa]CALLEE=f f(s[a1],s[a2])return nxt end
elseif nargs==3 then
return function(s)if pre then pre(s)end local f=s[fa]CALLEE=f f(s[a1],s[a2],s[a3])return nxt end
elseif nargs>0 then
local last=fa+nargs
return function(s)if pre then pre(s)end local f=s[fa]CALLEE=f f(unpack(s,a1,last))return nxt end
end
return function(s)if pre then pre(s)end local f=s[fa]CALLEE=f f(unpack(s,a1,s[3]))return nxt end
elseif nres== -1 then
if nargs==0 then
return function(s)if pre then pre(s)end local f=s[fa]CALLEE=f placeAll(s,fa,f())return nxt end
elseif nargs==1 then
return function(s)if pre then pre(s)end local f=s[fa]CALLEE=f placeAll(s,fa,f(s[a1]))return nxt end
elseif nargs==2 then
return function(s)if pre then pre(s)end local f=s[fa]CALLEE=f placeAll(s,fa,f(s[a1],s[a2]))return nxt end
elseif nargs>0 then
local last=fa+nargs
return function(s)if pre then pre(s)end local f=s[fa]CALLEE=f placeAll(s,fa,f(unpack(s,a1,last)))return nxt end
end
return function(s)if pre then pre(s)end local f=s[fa]CALLEE=f placeAll(s,fa,f(unpack(s,a1,s[3])))return nxt end
elseif nres==2 and nargs>=0 then
local last=fa+nargs
return function(s)if pre then pre(s)end local f=s[fa]CALLEE=f s[fa],s[a1]=f(unpack(s,a1,last))return nxt end
end
if nargs>=0 then
local last=fa+nargs
return function(s)if pre then pre(s)end local f=s[fa]CALLEE=f placeN(s,fa,nres,f(unpack(s,a1,last)))return nxt end
end
return function(s)if pre then pre(s)end local f=s[fa]CALLEE=f placeN(s,fa,nres,f(unpack(s,a1,s[3])))return nxt end
end
local function makeMethodCall(fa,objReg,key,nargs,nres,nxt,pre)
local a2,a3,a4=fa+2,fa+3,fa+4
local function missing(o)
error(format("attempt to call missing method '%s' of %s",key,typeof(o)))
end
if nres==1 and nargs>=1 and nargs<=3 then
if nargs==1 then
return function(s)
if pre then pre(s)end
local o=s[objReg]local f=o[key]
if f==nil then missing(o)end
CALLEE=f s[fa]=f(o)return nxt
end
elseif nargs==2 then
return function(s)
if pre then pre(s)end
local o=s[objReg]local f=o[key]
if f==nil then missing(o)end
CALLEE=f s[fa]=f(o,s[a2])return nxt
end
end
return function(s)
if pre then pre(s)end
local o=s[objReg]local f=o[key]
if f==nil then missing(o)end
CALLEE=f s[fa]=f(o,s[a2],s[a3])return nxt
end
elseif nres==0 and nargs>=1 and nargs<=3 then
if nargs==1 then
return function(s)
if pre then pre(s)end
local o=s[objReg]local f=o[key]
if f==nil then missing(o)end
CALLEE=f f(o)return nxt
end
elseif nargs==2 then
return function(s)
if pre then pre(s)end
local o=s[objReg]local f=o[key]
if f==nil then missing(o)end
CALLEE=f f(o,s[a2])return nxt
end
end
return function(s)
if pre then pre(s)end
local o=s[objReg]local f=o[key]
if f==nil then missing(o)end
CALLEE=f f(o,s[a2],s[a3])return nxt
end
end
local call=makeCall(fa,nargs,nres,nxt)
local a1=fa+1
return function(s)
if pre then pre(s)end
local o=s[objReg]local f=o[key]
if f==nil then missing(o)end
s[a1]=o
s[fa]=f
return call(s)
end
end
local function sequence(fns,from,to)
local count=to-from+1
local f1,f2,f3,f4,f5,f6=fns[from],fns[from+1],fns[from+2],fns[from+3],fns[from+4],fns[from+5]
if count==1 then
return f1
elseif count==2 then
return function(s)f1(s)return f2(s)end
elseif count==3 then
return function(s)f1(s)f2(s)return f3(s)end
elseif count==4 then
return function(s)f1(s)f2(s)f3(s)return f4(s)end
elseif count==5 then
return function(s)f1(s)f2(s)f3(s)f4(s)return f5(s)end
elseif count==6 then
return function(s)f1(s)f2(s)f3(s)f4(s)f5(s)return f6(s)end
end
local rest=sequence(fns,from+6,to)
return function(s)f1(s)f2(s)f3(s)f4(s)f5(s)f6(s)return rest(s)end
end
local function numericLoop(fns,count,loop)
local rLimit,rStep,rIndex,exit=loop[1],loop[2],loop[3],loop[5]
if count==0 then
return function(s)
local step,limit=s[rStep],s[rLimit]
local index=s[rIndex]
repeat
index+=step
until not(if step>0 then index<=limit else limit<=index)
s[rIndex]=index
return exit
end
end
if count>8 then
local all=sequence(fns,1,count)
fns,count={all},1
end
local f1,f2,f3,f4,f5,f6,f7,f8=fns[1],fns[2],fns[3],fns[4],fns[5],fns[6],fns[7],fns[8]
if count==1 then
return function(s)
local step,limit,index=s[rStep],s[rLimit],s[rIndex]
if step>0 then
repeat
f1(s)
index+=step
s[rIndex]=index
until not(index<=limit)
else
repeat
f1(s)
index+=step
s[rIndex]=index
until not(limit<=index)
end
return exit
end
elseif count==2 then
return function(s)
local step,limit,index=s[rStep],s[rLimit],s[rIndex]
if step>0 then
repeat
f1(s)f2(s)
index+=step
s[rIndex]=index
until not(index<=limit)
else
repeat
f1(s)f2(s)
index+=step
s[rIndex]=index
until not(limit<=index)
end
return exit
end
elseif count==3 then
return function(s)
local step,limit,index=s[rStep],s[rLimit],s[rIndex]
if step>0 then
repeat
f1(s)f2(s)f3(s)
index+=step
s[rIndex]=index
until not(index<=limit)
else
repeat
f1(s)f2(s)f3(s)
index+=step
s[rIndex]=index
until not(limit<=index)
end
return exit
end
elseif count==4 then
return function(s)
local step,limit,index=s[rStep],s[rLimit],s[rIndex]
if step>0 then
repeat
f1(s)f2(s)f3(s)f4(s)
index+=step
s[rIndex]=index
until not(index<=limit)
else
repeat
f1(s)f2(s)f3(s)f4(s)
index+=step
s[rIndex]=index
until not(limit<=index)
end
return exit
end
elseif count==5 then
return function(s)
local step,limit,index=s[rStep],s[rLimit],s[rIndex]
if step>0 then
repeat
f1(s)f2(s)f3(s)f4(s)f5(s)
index+=step
s[rIndex]=index
until not(index<=limit)
else
repeat
f1(s)f2(s)f3(s)f4(s)f5(s)
index+=step
s[rIndex]=index
until not(limit<=index)
end
return exit
end
elseif count==6 then
return function(s)
local step,limit,index=s[rStep],s[rLimit],s[rIndex]
if step>0 then
repeat
f1(s)f2(s)f3(s)f4(s)f5(s)f6(s)
index+=step
s[rIndex]=index
until not(index<=limit)
else
repeat
f1(s)f2(s)f3(s)f4(s)f5(s)f6(s)
index+=step
s[rIndex]=index
until not(limit<=index)
end
return exit
end
elseif count==7 then
return function(s)
local step,limit,index=s[rStep],s[rLimit],s[rIndex]
if step>0 then
repeat
f1(s)f2(s)f3(s)f4(s)f5(s)f6(s)f7(s)
index+=step
s[rIndex]=index
until not(index<=limit)
else
repeat
f1(s)f2(s)f3(s)f4(s)f5(s)f6(s)f7(s)
index+=step
s[rIndex]=index
until not(limit<=index)
end
return exit
end
elseif count==8 then
return function(s)
local step,limit,index=s[rStep],s[rLimit],s[rIndex]
if step>0 then
repeat
f1(s)f2(s)f3(s)f4(s)f5(s)f6(s)f7(s)f8(s)
index+=step
s[rIndex]=index
until not(index<=limit)
else
repeat
f1(s)f2(s)f3(s)f4(s)f5(s)f6(s)f7(s)f8(s)
index+=step
s[rIndex]=index
until not(limit<=index)
end
return exit
end
end
error("unreachable")
end
local function numericLoopRegion(body,mayLeave,loopEnd,straight,loop)
local rLimit,rStep,rIndex,exit=loop[1],loop[2],loop[3],loop[5]
if mayLeave then
return function(s)
local step,limit,index=s[rStep],s[rLimit],s[rIndex]
repeat
local pc=body(s)
if pc~=loopEnd then
return pc
end
if straight then
straight(s)
end
index+=step
s[rIndex]=index
until not(if step>0 then index<=limit else limit<=index)
return exit
end
elseif straight then
return function(s)
local step,limit,index=s[rStep],s[rLimit],s[rIndex]
repeat
body(s)
straight(s)
index+=step
s[rIndex]=index
until not(if step>0 then index<=limit else limit<=index)
return exit
end
end
return function(s)
local step,limit,index=s[rStep],s[rLimit],s[rIndex]
if step>0 then
repeat
body(s)
index+=step
s[rIndex]=index
until not(index<=limit)
else
repeat
body(s)
index+=step
s[rIndex]=index
until not(limit<=index)
end
return exit
end
end
local MAX_REGION_DEPTH=12
function buildRegions(ops,n,entry,fixed,successors,numericLoops,calls)
local preds,reached,stack={},{[entry]=true},{entry}
while#stack>0 do
local index=table.remove(stack)
local outs=successors[index]or(if fixed[index]then{fixed[index]}else nil)
if outs then
for _,target in outs do
preds[target]=(preds[target]or 0)+1
if not reached[target]then
reached[target]=true
table.insert(stack,target)
end
end
end
end
local leaders={[entry]=true}
for index in reached do
if(preds[index]or 0)~=1 then
leaders[index]=true
end
if calls[index]and fixed[index]then
leaders[fixed[index]]=true
end
local succ=successors[index]
if succ then
for _,target in succ do
leaders[target]=true
end
end
end
local blocks=clone(ops)
local nodes={}
for leader in leaders do
if leader>n or ops[leader]==auxSlot then
continue
end
local fns,count,index={},0,leader
while true do
count+=1
fns[count]=ops[index]
local target=fixed[index]
if target==nil or leaders[target]or target>n or ops[target]==auxSlot then
break
end
index=target
end
local node={entry=leader,exits={},canReturn=false,depth=1}
local succ,loop=successors[index],numericLoops[index]
if succ then
for _,target in succ do
node.exits[target]=true
end
elseif fixed[index]then
node.exits[fixed[index]]=true
else
node.canReturn=true
end
if loop and loop[4]==leader then
node.fn=numericLoop(fns,count-1,loop)
node.exits={[loop[5]]=true}
elseif node.exits[leader]then
local body=if count>1 then sequence(fns,1,count-1)else nil
local branch=fns[count]
node.fn=function(s)
local pc
repeat
if body then
body(s)
end
pc=branch(s)
until pc~=leader
return pc
end
node.exits[leader]=nil
elseif calls[index]and count>1 then
local call=calls[index]
local pre=sequence(fns,1,count-1)
node.fn=if call[5]
then makeMethodCall(call[1],call[5],call[6],call[2],call[3],call[4],pre)
else makeCall(call[1],call[2],call[3],call[4],pre)
SITES[node.fn]=SITES[fns[count]]
else
node.fn=sequence(fns,1,count)
if loop then
node.forn={straight=if count>1 then sequence(fns,1,count-1)else nil,loop=loop}
end
end
blocks[leader]=node.fn
nodes[leader]=node
end
local into={[entry]=1}
for _,node in nodes do
for target in node.exits do
into[target]=(into[target]or 0)+1
end
end
local function only(set)
local first=next(set)
return first~=nil and next(set,first)==nil and first
end
local function absorb(merged,parts)
merged.parts=parts
for _,part in parts do
for target in part.exits do
into[target]-=1
end
nodes[part.entry]=nil
end
for target in merged.exits do
into[target]=(into[target]or 0)+1
end
nodes[merged.entry]=merged
end
local function subset(set,allowed1,allowed2)
for target in set do
if target~=allowed1 and target~=allowed2 then
return false
end
end
return true
end
local function single(entryIndex,from)
local node=nodes[entryIndex]
return node and node~=from and into[entryIndex]==1 and node
end
local changed=true
while changed do
changed=false
local order={}
for e in nodes do
order[ #order+1]=e
end
table.sort(order)
for _,e in order do
local x=nodes[e]
if x==nil then
continue
end
local xfn=x.fn
if x.exits[e]then
local exits=clone(x.exits)
exits[e]=nil
local merged={entry=e,exits=exits,canReturn=x.canReturn,depth=x.depth+1,isLoop=true}
local numeric=x.fornBody
if numeric then
local body=numeric.body
merged.fn=numericLoopRegion(body.fn,body.canReturn,numeric.loopEnd,numeric.forn.straight,numeric.forn.loop)
else
merged.fn=function(s)
local pc
repeat
pc=xfn(s)
until pc~=e
return pc
end
end
absorb(merged,{x})
changed=true
continue
end
if x.depth>=MAX_REGION_DEPTH then
continue
end
local first=next(x.exits)
local second=first and next(x.exits,first)
if first and not second then
local y=single(first,x)
if y and y.depth<MAX_REGION_DEPTH then
local yfn,yEntry=y.fn,y.entry
local merged={entry=e,exits=clone(y.exits),canReturn=x.canReturn or y.canReturn,depth=math.max(x.depth,y.depth)+1}
if x.canReturn then
merged.fn=function(s)
local pc=xfn(s)
if pc~=yEntry then
return pc
end
return yfn(s)
end
else
merged.fn=function(s)
xfn(s)
return yfn(s)
end
end
if y.forn and y.forn.loop[4]==e then
merged.fornBody={body=x,forn=y.forn,loopEnd=yEntry}
end
absorb(merged,{x,y})
changed=true
end
elseif first and second and next(x.exits,second)==nil then
local done=false
for _,pair in{{first,second},{second,first}}do
local t,j=single(pair[1],x),pair[2]
if t and t.depth<MAX_REGION_DEPTH and subset(t.exits,j,e)then
local tfn,tEntry=t.fn,t.entry
local exits=clone(t.exits)
exits[j]=true
local merged={entry=e,exits=exits,canReturn=x.canReturn or t.canReturn,depth=math.max(x.depth,t.depth)+1}
merged.fn=function(s)
local pc=xfn(s)
if pc==tEntry then
return tfn(s)
end
return pc
end
absorb(merged,{x,t})
changed,done=true,true
break
end
end
if not done then
local t,f=single(first,x),single(second,x)
local join=t and only(t.exits)
if t and f and t.depth<MAX_REGION_DEPTH and f.depth<MAX_REGION_DEPTH
and(next(t.exits)==nil or join)and subset(f.exits,join or only(f.exits),nil)
and(join==nil or subset(f.exits,join,nil))then
local tfn,tEntry,ffn=t.fn,t.entry,f.fn
local exits=clone(t.exits)
for target in f.exits do
exits[target]=true
end
local merged={entry=e,exits=exits,canReturn=x.canReturn or t.canReturn or f.canReturn,depth=math.max(x.depth,t.depth,f.depth)+1}
merged.fn=function(s)
if xfn(s)==tEntry then
return tfn(s)
end
return ffn(s)
end
if x.canReturn then
local fEntry=f.entry
merged.fn=function(s)
local pc=xfn(s)
if pc==tEntry then
return tfn(s)
elseif pc==fEntry then
return ffn(s)
end
return pc
end
end
absorb(merged,{x,t,f})
changed=true
end
end
end
end
end
local function install(node)
if node.isLoop or node.parts==nil then
blocks[node.entry]=node.fn
else
for _,part in node.parts do
install(part)
end
end
end
for _,node in nodes do
install(node)
end
return blocks
end
local function fuseCompare(code,j,resolve,a,value,sameLine)
local insn=code[j]
if insn==nil or not sameLine then
return nil
end
local op=band(insn,255)
if op<OP.JUMPIFEQ or op>OP.JUMPIFNOTLT then
return nil
end
local ja,other=band(rshift(insn,8),255),code[j+1]
local d=rshift(insn,16)
if d>=0x8000 then
d-=0x10000
end
local target,fall=resolve(j+1+d),resolve(j+2)
local ra=a+R
local reg
local constRight=other==a and ja~=a
if constRight then
reg=ja+R
elseif ja==a and other~=a then
reg=other+R
else
return nil
end
local fn
if op==OP.JUMPIFEQ then
fn=function(s)s[ra]=value if s[reg]==value then return target end return fall end
elseif op==OP.JUMPIFNOTEQ then
fn=function(s)s[ra]=value if s[reg]==value then return fall end return target end
elseif constRight then
if op==OP.JUMPIFLE then
fn=function(s)s[ra]=value if s[reg]<=value then return target end return fall end
elseif op==OP.JUMPIFLT then
fn=function(s)s[ra]=value if s[reg]<value then return target end return fall end
elseif op==OP.JUMPIFNOTLE then
fn=function(s)s[ra]=value if s[reg]<=value then return fall end return target end
else
fn=function(s)s[ra]=value if s[reg]<value then return fall end return target end
end
else
if op==OP.JUMPIFLE then
fn=function(s)s[ra]=value if value<=s[reg]then return target end return fall end
elseif op==OP.JUMPIFLT then
fn=function(s)s[ra]=value if value<s[reg]then return target end return fall end
elseif op==OP.JUMPIFNOTLE then
fn=function(s)s[ra]=value if value<=s[reg]then return fall end return target end
else
fn=function(s)s[ra]=value if value<s[reg]then return fall end return target end
end
end
return fn,{target,fall}
end
local function siteName(p,i)
local line=p.lines and p.lines[i]
return p.chunk..":"..(line or 0)
end
translate=function(p)
local code,k,upMutable=p.code,p.k,p.upMutable
local envIndex=p.nups+1
local n= #code
local ops=create(n)
local alias={}
local fixed={}
local successors={}
local numericLoops={}
local calls={}
do
local i=1
while i<=n do
local insn=code[i]
local op=band(insn,255)
if op==OP.NEWCLOSURE or op==OP.DUPCLOSURE then
local d=rshift(insn,16)
local child=if op==OP.NEWCLOSURE then p.protos[d+1]else k[d+1]
if type(child)~="table"or child.code==nil then
error("closure instruction refers to an unknown function",0)
end
for ui=1,child.nups do
local capture=code[i+ui]
local kind,index=band(rshift(capture,8),255),band(rshift(capture,16),255)
if kind==CAPTURE_REF or(kind==CAPTURE_UPVAL and upMutable[index+1])then
child.upMutable[ui]=true
end
end
end
i+=if HAS_AUX[op]then 2 else 1
end
end
do
local i=1
while i<=n do
local insn=code[i]
local op=band(insn,255)
local d=rshift(insn,16)
if d>=0x8000 then
d-=0x10000
end
if op==OP.NOP or op==OP.BREAK or op==OP.COVERAGE or op==OP.PREPVARARGS
or op==OP.FASTCALL or op==OP.FASTCALL1 or op==OP.FASTPCALL then
alias[i]=i+1
elseif op==OP.FASTCALL2 or op==OP.FASTCALL2K or op==OP.FASTCALL3 then
alias[i]=i+2
elseif op==OP.JUMP or op==OP.JUMPBACK then
alias[i]=i+1+d
elseif op==OP.JUMPX then
alias[i]=i+1+(if band(insn,0x80000000)~=0 then rshift(insn,8)-0x1000000 else rshift(insn,8))
elseif op==OP.CMPPROTO then
alias[i]=i+1+d
end
i+=if HAS_AUX[op]then 2 else 1
end
end
local function resolve(index)
local steps=0
while alias[index]and steps<1000 do
index=alias[index]
steps+=1
end
return index
end
local lines=p.lines
local function sameLine(x,y)
return lines==nil or lines[x]==lines[y]
end
local function fieldAfter(j,a,from)
local insn=code[j]
if insn and band(insn,255)==OP.GETTABLEKS and band(rshift(insn,16),255)==a and sameLine(from,j)then
return band(rshift(insn,8),255)+R,k[code[j+1]+1],resolve(j+2)
end
return nil
end
local i=1
while i<=n do
local insn=code[i]
local op=band(insn,255)
local a=band(rshift(insn,8),255)
local b=band(rshift(insn,16),255)
local c=rshift(insn,24)
local d=rshift(insn,16)
if d>=0x8000 then
d-=0x10000
end
local aux=code[i+1]
local ra,rb,rc=a+R,b+R,c+R
local length=if HAS_AUX[op]then 2 else 1
local child=nil
if op==OP.NEWCLOSURE then
child=p.protos[d+1]
length=1+child.nups
elseif op==OP.DUPCLOSURE then
child=k[d+1]
length=1+child.nups
end
local nxt=resolve(i+length)
local fn
local succ,fixedTo,ends=nil,nil,false
if alias[i]then
elseif op==OP.CAPTURE then
fn=auxSlot
elseif op==OP.LOADNIL then
fn=function(s)s[ra]=nil return nxt end
elseif op==OP.LOADB then
local value,target=b~=0,resolve(i+1+c)
if c==0 then
fn=function(s)s[ra]=value return nxt end
else
fn=function(s)s[ra]=value return target end
fixedTo=target
end
elseif op==OP.LOADN then
fn,succ=fuseCompare(code,i+1,resolve,a,d,sameLine(i,i+1))
if not fn then
fn=function(s)s[ra]=d return nxt end
end
elseif op==OP.LOADK or op==OP.LOADKX then
local value=if op==OP.LOADK then k[d+1]else k[aux+1]
fn,succ=fuseCompare(code,i+length,resolve,a,value,sameLine(i,i+length))
if not fn then
fn=function(s)s[ra]=value return nxt end
end
elseif op==OP.MOVE then
fn=function(s)s[ra]=s[rb]return nxt end
elseif op==OP.GETGLOBAL then
local key=k[aux+1]
if FENV_NAMES[key]then
fn=function(s)s[ra]=adapt(key,s[1][envIndex][key])return nxt end
else
fn=function(s)s[ra]=s[1][envIndex][key]return nxt end
end
elseif op==OP.SETGLOBAL then
local key=k[aux+1]
fn=function(s)s[1][envIndex][key]=s[ra]return nxt end
elseif op==OP.GETUPVAL then
local index=b+1
local ra2,key2,after=fieldAfter(i+1,a,i)
if upMutable[index]then
fn=function(s)local box=s[1][index]s[ra]=box[1][box[2]]return nxt end
elseif ra2 then
fn=function(s)local v=s[1][index]s[ra]=v s[ra2]=v[key2]return after end
fixedTo=after
else
fn=function(s)s[ra]=s[1][index]return nxt end
end
elseif op==OP.SETUPVAL then
local index=b+1
if upMutable[index]then
fn=function(s)local box=s[1][index]box[1][box[2]]=s[ra]return nxt end
else
fn=function(s)s[1][index]=s[ra]return nxt end
end
elseif op==OP.CLOSEUPVALS then
fn=function(s)
local open=s[4]
if open then
for index,box in open do
if index>=ra then
box[1]={s[index]}
box[2]=1
open[index]=nil
end
end
end
return nxt
end
elseif op==OP.GETIMPORT then
local count=rshift(aux,30)
local k1=k[band(rshift(aux,20),1023)+1]
local k2=k[band(rshift(aux,10),1023)+1]
local k3=k[band(aux,1023)+1]
if FENV_NAMES[k1]then
if count==1 then
fn=function(s)s[ra]=adapt(k1,s[1][envIndex][k1])return nxt end
elseif count==2 then
fn=function(s)s[ra]=adapt(k1,s[1][envIndex][k1])[k2]return nxt end
else
fn=function(s)s[ra]=adapt(k1,s[1][envIndex][k1])[k2][k3]return nxt end
end
elseif count==1 then
fn=function(s)s[ra]=s[1][envIndex][k1]return nxt end
elseif count==2 then
fn=function(s)s[ra]=s[1][envIndex][k1][k2]return nxt end
else
fn=function(s)s[ra]=s[1][envIndex][k1][k2][k3]return nxt end
end
elseif op==OP.GETTABLE then
local ra2,key2,after=fieldAfter(i+1,a,i)
if ra2 then
fn=function(s)local v=s[rb][s[rc]]s[ra]=v s[ra2]=v[key2]return after end
fixedTo=after
else
fn=function(s)s[ra]=s[rb][s[rc]]return nxt end
end
elseif op==OP.SETTABLE then
fn=function(s)s[rb][s[rc]]=s[ra]return nxt end
elseif op==OP.GETTABLEKS or op==OP.GETUDATAKS then
local key=k[(if op==OP.GETUDATAKS then band(aux,0xffff)else aux)+1]
local ra2,key2,after=fieldAfter(i+2,a,i)
if ra2 then
fn=function(s)local v=s[rb][key]s[ra]=v s[ra2]=v[key2]return after end
fixedTo=after
else
fn=function(s)s[ra]=s[rb][key]return nxt end
end
elseif op==OP.SETTABLEKS or op==OP.SETUDATAKS then
local key=k[(if op==OP.SETUDATAKS then band(aux,0xffff)else aux)+1]
fn=function(s)s[rb][key]=s[ra]return nxt end
elseif op==OP.GETTABLEN then
local key=c+1
fn=function(s)s[ra]=s[rb][key]return nxt end
elseif op==OP.SETTABLEN then
local key=c+1
fn=function(s)s[rb][key]=s[ra]return nxt end
elseif op==OP.NEWCLOSURE or op==OP.DUPCLOSURE then
local nups=child.nups
local childEnv=nups+1
local childMutable=child.upMutable
local kinds,sources,wrap=create(nups),create(nups),create(nups)
local cacheable=op==OP.DUPCLOSURE
for ui=1,nups do
local capture=code[i+ui]
local kind,index=band(rshift(capture,8),255),band(rshift(capture,16),255)
kinds[ui]=kind
if kind==CAPTURE_UPVAL then
sources[ui]=index+1
wrap[ui]=childMutable[ui]==true and not upMutable[index+1]
else
sources[ui]=index+R
wrap[ui]=kind==CAPTURE_VAL and childMutable[ui]==true
end
if childMutable[ui]then
cacheable=false
end
end
local function make(s)
local parent=s[1]
local cl=create(childEnv)
cl[childEnv]=parent[envIndex]
local f=newFunction(child,cl)
s[ra]=f
for ui=1,nups do
local kind,source=kinds[ui],sources[ui]
local value
if kind==CAPTURE_VAL then
value=s[source]
elseif kind==CAPTURE_UPVAL then
value=parent[source]
else
local open=s[4]
if not open then
open={}
s[4]=open
end
value=open[source]
if value==nil then
value={s,source}
open[source]=value
end
end
cl[ui]=if wrap[ui]then{{value},1}else value
end
return f,cl
end
if not cacheable then
fn=function(s)make(s)return nxt end
elseif nups==0 then
local lastFn,lastEnv=nil,nil
fn=function(s)
local env=s[1][envIndex]
if lastFn and env==lastEnv then
s[ra]=lastFn
else
lastFn,lastEnv=make(s),env
end
return nxt
end
else
local lastFn,lastCl,lastEnv=nil,nil,nil
fn=function(s)
if lastFn and s[1][envIndex]==lastEnv then
local parent,same=s[1],true
for ui=1,nups do
local source=sources[ui]
local value=if kinds[ui]==CAPTURE_VAL then s[source]else parent[source]
if not rawequal(value,lastCl[ui])then
same=false
break
end
end
if same then
s[ra]=lastFn
return nxt
end
end
lastFn,lastCl=make(s)
lastEnv=s[1][envIndex]
return nxt
end
end
elseif op==OP.NAMECALL or op==OP.NAMECALLUDATA then
local key=k[(if op==OP.NAMECALLUDATA then band(aux,0xffff)else aux)+1]
local call=code[i+2]
local callOp=band(call,255)
if(callOp==OP.CALL or callOp==OP.CALLFB)and band(rshift(call,8),255)==a then
local nargs=band(rshift(call,16),255)-1
local nres=rshift(call,24)-1
local after=resolve(i+2+(if callOp==OP.CALLFB then 2 else 1))
fn=makeMethodCall(ra,rb,key,nargs,nres,after)
fixedTo=after
calls[i]={ra,nargs,nres,after,rb,key}
else
local a1=ra+1
fn=function(s)
local o=s[rb]
local f=o[key]
if f==nil then
error(format("attempt to call missing method '%s' of %s",key,typeof(o)))
end
s[a1]=o
s[ra]=f
return nxt
end
end
elseif op==OP.CALL or op==OP.CALLFB then
if op==OP.CALLFB then
end
fn=makeCall(ra,b-1,c-1,nxt)
calls[i]={ra,b-1,c-1,nxt}
elseif op==OP.RETURN then
if b==0 then
fn=function()return-ra end
else
local last=ra+b-2
fn=function(s)s[3]=last return-ra end
end
ends=true
elseif op==OP.JUMPIF then
local target=resolve(i+1+d)
fn=function(s)if s[ra]then return target end return nxt end
succ={target,nxt}
elseif op==OP.JUMPIFNOT then
local target=resolve(i+1+d)
fn=function(s)if s[ra]then return nxt end return target end
succ={target,nxt}
elseif op>=OP.JUMPIFEQ and op<=OP.JUMPIFNOTLT then
local target,other=resolve(i+1+d),aux+R
if op==OP.JUMPIFEQ then
fn=function(s)if s[ra]==s[other]then return target end return nxt end
elseif op==OP.JUMPIFLE then
fn=function(s)if s[ra]<=s[other]then return target end return nxt end
elseif op==OP.JUMPIFLT then
fn=function(s)if s[ra]<s[other]then return target end return nxt end
elseif op==OP.JUMPIFNOTEQ then
fn=function(s)if s[ra]==s[other]then return nxt end return target end
elseif op==OP.JUMPIFNOTLE then
fn=function(s)if s[ra]<=s[other]then return nxt end return target end
else
fn=function(s)if s[ra]<s[other]then return nxt end return target end
end
succ={target,nxt}
elseif op==OP.JUMPXEQKNIL or op==OP.JUMPXEQKB or op==OP.JUMPXEQKN or op==OP.JUMPXEQKS then
local target=resolve(i+1+d)
local negate=band(aux,0x80000000)~=0
local value=if op==OP.JUMPXEQKNIL then nil
elseif op==OP.JUMPXEQKB then band(aux,1)==1
else k[band(aux,0xffffff)+1]
if negate then
fn=function(s)if s[ra]==value then return nxt end return target end
else
fn=function(s)if s[ra]==value then return target end return nxt end
end
succ={target,nxt}
elseif op==OP.ADD then
fn=function(s)s[ra]=s[rb]+s[rc]return nxt end
elseif op==OP.SUB then
fn=function(s)s[ra]=s[rb]-s[rc]return nxt end
elseif op==OP.MUL then
fn=function(s)s[ra]=s[rb]*s[rc]return nxt end
elseif op==OP.DIV then
fn=function(s)s[ra]=s[rb]/s[rc]return nxt end
elseif op==OP.MOD then
fn=function(s)s[ra]=s[rb]%s[rc]return nxt end
elseif op==OP.POW then
fn=function(s)s[ra]=s[rb]^s[rc]return nxt end
elseif op==OP.IDIV then
fn=function(s)s[ra]=s[rb]//s[rc]return nxt end
elseif op>=OP.ADDK and op<=OP.POWK or op==OP.IDIVK then
local kc=k[c+1]
if op==OP.ADDK then
fn=function(s)s[ra]=s[rb]+kc return nxt end
elseif op==OP.SUBK then
fn=function(s)s[ra]=s[rb]-kc return nxt end
elseif op==OP.MULK then
fn=function(s)s[ra]=s[rb]*kc return nxt end
elseif op==OP.DIVK then
fn=function(s)s[ra]=s[rb]/kc return nxt end
elseif op==OP.MODK then
fn=function(s)s[ra]=s[rb]%kc return nxt end
elseif op==OP.POWK then
fn=function(s)s[ra]=s[rb]^kc return nxt end
else
fn=function(s)s[ra]=s[rb]//kc return nxt end
end
elseif op==OP.SUBRK then
local kb=k[b+1]
fn=function(s)s[ra]=kb-s[rc]return nxt end
elseif op==OP.DIVRK then
local kb=k[b+1]
fn=function(s)s[ra]=kb/s[rc]return nxt end
elseif op==OP.AND then
fn=function(s)s[ra]=s[rb]and s[rc]return nxt end
elseif op==OP.OR then
fn=function(s)s[ra]=s[rb]or s[rc]return nxt end
elseif op==OP.ANDK then
local kc=k[c+1]
fn=function(s)s[ra]=s[rb]and kc return nxt end
elseif op==OP.ORK then
local kc=k[c+1]
fn=function(s)s[ra]=s[rb]or kc return nxt end
elseif op==OP.CONCAT then
local count=c-b+1
if count==2 then
fn=function(s)s[ra]=s[rb]..s[rc]return nxt end
elseif count==3 then
local r2=rb+1
fn=function(s)s[ra]=s[rb]..s[r2]..s[rc]return nxt end
elseif count==4 then
local r2,r3=rb+1,rb+2
fn=function(s)s[ra]=s[rb]..s[r2]..s[r3]..s[rc]return nxt end
else
fn=function(s)
local value=s[rc]
for r=rc-1,rb,-1 do
value=s[r]..value
end
s[ra]=value
return nxt
end
end
elseif op==OP.NOT then
fn=function(s)s[ra]=not s[rb]return nxt end
elseif op==OP.MINUS then
fn=function(s)s[ra]= -s[rb]return nxt end
elseif op==OP.LENGTH then
fn=function(s)s[ra]= #s[rb]return nxt end
elseif op==OP.NEWTABLE then
if aux>0 or b>0 then
local template=sizedTable(aux,if b>0 then 2^(b-1)else 0)
fn=function(s)s[ra]=clone(template)return nxt end
else
fn=function(s)s[ra]={}return nxt end
end
elseif op==OP.DUPTABLE then
local template=k[d+1]
fn=function(s)s[ra]=clone(template)return nxt end
elseif op==OP.SETLIST then
local start=aux
if c==0 then
fn=function(s)move(s,rb,s[3],start,s[ra])return nxt end
else
local last=rb+c-2
fn=function(s)move(s,rb,last,start,s[ra])return nxt end
end
elseif op==OP.FORNPREP then
local rLimit,rStep,rIndex=ra,ra+1,ra+2
local target=resolve(i+1+d)
local function prepare(s)
for _,field in{{rIndex,"initial value"},{rLimit,"limit"},{rStep,"step"}}do
local value=s[field[1]]
if type(value)~="number"then
local number=if type(value)=="string"then tonumber(value)else nil
if number==nil then
error(format("invalid 'for' %s (number expected, got %s)",field[2],typeof(value)))
end
s[field[1]]=number
end
end
end
fn=function(s)
local limit,step,index=s[rLimit],s[rStep],s[rIndex]
if type(limit)~="number"or type(step)~="number"or type(index)~="number"then
prepare(s)
limit,step,index=s[rLimit],s[rStep],s[rIndex]
end
if step>0 then
if index<=limit then
return nxt
end
elseif limit<=index then
return nxt
end
return target
end
succ={target,nxt}
elseif op==OP.FORNLOOP then
local rLimit,rStep,rIndex=ra,ra+1,ra+2
local target=resolve(i+1+d)
fn=function(s)
local step=s[rStep]
local index=s[rIndex]+step
s[rIndex]=index
if step>0 then
if index<=s[rLimit]then
return target
end
elseif s[rLimit]<=index then
return target
end
return nxt
end
succ={target,nxt}
numericLoops[i]={rLimit,rStep,rIndex,target,nxt}
elseif op==OP.FORGPREP or op==OP.FORGPREP_NEXT or op==OP.FORGPREP_INEXT then
local target=resolve(i+1+d)
local rState,rControl=ra+1,ra+2
fn=function(s)
local gen=s[ra]
if type(gen)~="function"then
local mt=getmetatable(gen)
local iter=type(mt)=="table"and rawget(mt,"__iter")
if iter then
local f,state,control=iter(gen)
if f==nil then
error("attempt to call a nil value")
end
s[ra],s[rState],s[rControl]=f,state,control
elseif type(mt)=="table"and rawget(mt,"__call")then
elseif type(gen)=="table"then
s[ra],s[rState],s[rControl]=next,gen,nil
else
error(format("attempt to iterate over a %s value",typeof(gen)))
end
end
return target
end
fixedTo=target
elseif op==OP.FORGLOOP then
local target=resolve(i+1+d)
local count=band(aux,255)
local rState,rControl,rVar=ra+1,ra+2,ra+3
local rVar2=ra+4
if count==1 then
fn=function(s)
local f=s[ra]
CALLEE=f
local v=f(s[rState],s[rControl])
if v==nil then
return nxt
end
s[rControl],s[rVar]=v,v
return target
end
elseif count==2 then
fn=function(s)
local f=s[ra]
CALLEE=f
local v,w=f(s[rState],s[rControl])
if v==nil then
return nxt
end
s[rControl],s[rVar],s[rVar2]=v,v,w
return target
end
else
fn=function(s)
local f=s[ra]
CALLEE=f
placeN(s,rVar,count,f(s[rState],s[rControl]))
local v=s[rVar]
if v==nil then
return nxt
end
s[rControl]=v
return target
end
end
succ={target,nxt}
elseif op==OP.GETVARARGS then
if b==0 then
fn=function(s)
local varargs=s[2]
local count=varargs.n
move(varargs,1,count,ra,s)
s[3]=ra+count-1
return nxt
end
elseif b==2 then
fn=function(s)s[ra]=s[2][1]return nxt end
else
local count=b-1
fn=function(s)move(s[2],1,count,ra,s)return nxt end
end
else
fn=unsupported(OP_NAMES[op+1]or tostring(op))
end
if fn then
ops[i]=fn
SITES[fn]=siteName(p,i)
if ends then
elseif succ then
successors[i]=succ
else
fixed[i]=fixedTo or nxt
end
end
if HAS_AUX[op]then
ops[i+1]=auxSlot
i+=2
else
i+=1
end
end
for index=1,n do
if ops[index]==nil then
ops[index]=auxSlot
end
end
local blocks=buildRegions(ops,n,resolve(1),fixed,successors,numericLoops,calls)
for index in alias do
local target=resolve(index)
blocks[index]=if alias[target]then function()return target end else blocks[target]
end
local frame=create(p.maxStack+R,nil)
frame[1],frame[2],frame[3],frame[4]=false,false,0,false
p.frame=frame
p.ops=blocks
return blocks
end
local DEFAULT_GLOBALS={
assert=assert,error=error,getmetatable=getmetatable,ipairs=ipairs,
next=next,pairs=pairs,pcall=pcall,print=print,rawequal=rawequal,
rawget=rawget,rawlen=rawlen,rawset=rawset,select=select,
setmetatable=setmetatable,tonumber=tonumber,tostring=tostring,
type=type,typeof=typeof,unpack=unpack,xpcall=xpcall,
newproxy=newproxy,gcinfo=gcinfo,_VERSION=_VERSION,
bit32=bit32,buffer=buffer,coroutine=coroutine,debug=debug,
math=math,os=os,string=string,table=table,utf8=utf8,vector=vector,
game=game,workspace=workspace,Game=Game,Workspace=Workspace,
plugin=plugin,shared=shared,_G=_G,Enum=Enum,task=task,
require=require,warn=warn,tick=tick,time=time,elapsedTime=elapsedTime,
wait=wait,delay=delay,spawn=spawn,settings=settings,UserSettings=UserSettings,
DebuggerManager=DebuggerManager,PluginManager=PluginManager,stats=stats,
Instance=Instance,Vector2=Vector2,Vector2int16=Vector2int16,
Vector3=Vector3,Vector3int16=Vector3int16,CFrame=CFrame,Color3=Color3,
ColorSequence=ColorSequence,ColorSequenceKeypoint=ColorSequenceKeypoint,
NumberRange=NumberRange,NumberSequence=NumberSequence,
NumberSequenceKeypoint=NumberSequenceKeypoint,UDim=UDim,UDim2=UDim2,
Rect=Rect,Region3=Region3,Region3int16=Region3int16,Ray=Ray,
BrickColor=BrickColor,TweenInfo=TweenInfo,PhysicalProperties=PhysicalProperties,
Random=Random,DateTime=DateTime,Faces=Faces,Axes=Axes,
RaycastParams=RaycastParams,OverlapParams=OverlapParams,Font=Font,
PathWaypoint=PathWaypoint,CatalogSearchParams=CatalogSearchParams,
SharedTable=SharedTable,Content=Content,FloatCurveKey=FloatCurveKey,
RotationCurveKey=RotationCurveKey,Path2DControlPoint=Path2DControlPoint,
SecurityCapabilities=SecurityCapabilities,
getfenv=getfenvStandIn(nil),
setfenv=setfenvStandIn(nil),
}
table.freeze(DEFAULT_GLOBALS)
local function newDefaultEnvironment()
return setmetatable({},{__index=DEFAULT_GLOBALS,__metatable="The metatable is locked"})
end
function LumenVM.load(bytecode:string,env:{[any]:any}?,chunkName:string?)
if type(bytecode)~="string"then
return nil,"bytecode must be a string, got "..typeof(bytecode)
end
local chunk=chunkId(chunkName or"LumenVM")
local ok,main,compileError=pcall(readBytecode,bytecode,chunk)
if not ok then
local message=tostring(main)
if find(message,"out of bounds",1,true)then
message="truncated bytecode"
end
return nil,chunk..": invalid bytecode: "..message
elseif main==nil then
return nil,compileError
end
local cl={adoptEnvironment(env or newDefaultEnvironment())}
return newFunction(main,cl)
end
function LumenVM.getfenv(fn)
if not isScriptFunction(fn)then
error("bad argument #1 to 'getfenv' (function from a LumenVM script expected)",2)
end
return fn(ENV_SENTINEL)
end
function LumenVM.setfenv(fn,env)
if not isScriptFunction(fn)then
error("bad argument #1 to 'setfenv' (function from a LumenVM script expected)",2)
elseif type(env)~="table"then
error("bad argument #2 to 'setfenv' (table expected, got "..typeof(env)..")",2)
end
fn(ENV_SENTINEL,env)
return fn
end
return setmetatable(LumenVM,{
__call=function(_,bytecode,env,chunkName)
return LumenVM.load(bytecode,env,chunkName)
end,
})
end)()
local LumenLuau={}
local function isLuauBytecode(value)
if type(value)~="string"then
return false
end
local first=byte(value,1)
if first==nil or first>14 or first==1 or first==2 then
return false
elseif first==9 or first==10 or first==13 then
return utf8.len(value)==nil
end
return true
end
function LumenLuau.compile(source:string,chunkName:string?)
if type(source)~="string"then
return nil,"source must be a string, got "..type(source)
end
local chunk=chunkId(chunkName or source)
local ok,tree=pcall(parse,source,chunk)
if not ok then
return nil,tostring(tree)
end
local compiled,bytecode=pcall(compileLuau,tree,chunk)
if not compiled then
return nil,tostring(bytecode)
end
return bytecode
end
LumenLuau.toBytecode=LumenLuau.compile
function LumenLuau.load(bytecode:string,env:{[any]:any}?,chunkName:string?)
return LumenVM.load(bytecode,env,chunkName)
end
function LumenLuau.loadstring(source:string,env:{[any]:any}?,chunkName:string?)
if isLuauBytecode(source)then
return LumenVM.load(source,env,chunkName)
end
local bytecode,err=LumenLuau.compile(source,chunkName)
if not bytecode then
return nil,err
end
return LumenVM.load(bytecode,env,chunkName or source)
end
function LumenLuau.run(source:string,env:{[any]:any}?,...)
local fn,err=LumenLuau.loadstring(source,env)
if not fn then
error(err,2)
end
return fn(...)
end
LumenLuau.getfenv=LumenVM.getfenv
LumenLuau.setfenv=LumenVM.setfenv
return setmetatable(LumenLuau,{
__call=function(_,source,env,chunkName)
return LumenLuau.loadstring(source,env,chunkName)
end,
})
