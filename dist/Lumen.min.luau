--!optimize 2
-- Lumen (minified). Readable source, documentation and license (MIT): https://github.com/DrewBokman/Lumen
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
local BREAK,CONTINUE,RETURN_ONE,RETURN_MANY=1,2,3,4
local NO_VALUES={n=0}
local SITES=setmetatable({},{__mode="k"})
local info=debug.info
local MODULE_SOURCE=info(1,"s")
local lastErrorLine=nil
local SITE_LINES,siteLineCount={},0
local function siteLine(site)
local line=SITE_LINES[site]
if line==nil then
line=tonumber(match(site,":(%d+)$"))
if siteLineCount>=50000 then
clear(SITE_LINES)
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
if site and site~=true then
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
local function finishProtected(ok,...)
if ok then
return...
end
error((...),0)
end
local function protect(run,...)
return finishProtected(xpcall(run,locateError,...))
end
local FINISH_LINE=info(finishProtected,"l")
local ENV_SENTINEL={}
local ENTRY_LINE,RUN_LINE
local KIND_OTHER,KIND_ENTRY,KIND_RUN,KIND_FINISH=0,1,2,3
local FRAME_KINDS=setmetatable({},{__mode="k"})
local function frameKind(fn)
local kind=FRAME_KINDS[fn]
if kind==nil then
local source,defined=info(fn,"sl")
if source~=MODULE_SOURCE then
kind=source
elseif defined==ENTRY_LINE then
kind=KIND_ENTRY
elseif defined==RUN_LINE then
kind=KIND_RUN
elseif defined==FINISH_LINE then
kind=KIND_FINISH
else
kind=KIND_OTHER
end
if ENTRY_LINE~=nil then
FRAME_KINDS[fn]=kind
end
end
return kind
end
local function isScriptFunction(fn)
return type(fn)=="function"and frameKind(fn)==KIND_ENTRY
end
local function functionAtLevel(level)
local count=0
local pending=nil
local i=3
while true do
local fn=info(i,"f")
if fn==nil then
return nil
end
local kind=frameKind(fn)
if pending then
if kind==KIND_ENTRY then
if pending=="want"then
return fn,true
end
pending=nil
end
elseif type(kind)=="number"then
if kind==KIND_RUN then
count+=1
pending=if count==level then"want"else"skip"
elseif kind==KIND_ENTRY then
count+=1
if count==level then
return fn,true
end
end
else
count+=1
if count==level then
return fn,false
end
end
i+=1
end
end
local function levelOf(target,name)
local level=if target==nil then 1 else tonumber(target)
if level==nil or level<0 or level~=level then
error(format("invalid argument #1 to '%s' (invalid level)",name),3)
end
return level-level%1
end
local standIns=setmetatable({},{__mode="k"})
local STANDIN_BUILTINS=setmetatable({},{__mode="k"})
local function hostFunction(fn)
if type(frameKind(fn))=="number"then
return STANDIN_BUILTINS[fn]
end
return fn
end
local NO_NATIVE={}
local function getfenvStandIn(native)
return function(target)
if type(target)=="function"then
if isScriptFunction(target)then
return target(ENV_SENTINEL)
end
target=hostFunction(target)
if target and native then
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
local fn,isScript=functionAtLevel(level)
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
local host=hostFunction(target)
if host and native then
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
local fn,isScript=functionAtLevel(level)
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
local INFO_SENTINEL={}
local STANDIN_NAMES=setmetatable({},{__mode="k"})
local function collectFrames(limit,thread,start)
local frames,count={},0
local pendingLine=nil
local inRun=false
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
if site and site~=true then
pendingLine=siteLine(site)
end
end
elseif kind==KIND_ENTRY then
count+=1
frames[count]={fn=fn,line=pendingLine or(unwound and lastErrorLine)or-1}
pendingLine,inRun,unwound=nil,false,false
elseif kind==KIND_RUN then
inRun=true
elseif kind==KIND_FINISH then
unwound=true
elseif not inRun then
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
local inRun,unwound=false,false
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
if site and site~=true then
pendingLine=siteLine(site)
end
end
elseif kind==KIND_ENTRY then
count+=1
if count==level then
return fn,nil,pendingLine or(unwound and lastErrorLine)or-1,i-1
end
pendingLine,inRun,unwound=nil,false,false
elseif kind==KIND_RUN then
inRun=true
elseif kind==KIND_FINISH then
unwound=true
elseif not inRun then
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
local function scriptNameAndSource(fn)
local name,_,_,_,source=scriptInfo(fn)
return name,source
end
noteFatalError=function()
if info(3,"f")==error and info(4,"f")==finishProtected then
return
end
local i,protecting=4,false
while true do
local fn=info(i,"f")
if fn==nil then
break
elseif protecting then
if fn~=protect then
return
end
protecting=false
end
if fn==pcall or fn==xpcall then
protecting=true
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
local _,chunkName=scriptNameAndSource(fn)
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
name,chunkName=scriptNameAndSource(frame.fn)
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
lines[n]=if name~=""then position.." function "..name else position
end
end
lines[n+1]=""
return concat(lines,"\n")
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
local o1,o2,o3=byte(options,1,3)
if o1==o2 or o1==o3 or(o2~=nil and o2==o3)then
error("invalid argument #2 to 'info' (duplicate option)",3)
elseif count==1 then
return pick(options,source,line,name,fn)
elseif count==2 then
return pick(char(o1),source,line,name,fn),pick(char(o2),source,line,name,fn)
elseif count==3 then
return pick(char(o1),source,line,name,fn),pick(char(o2),source,line,name,fn),pick(char(o3),source,line,name,fn)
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
local function isBuiltin(value,name)
return type(value)=="function"and info(value,"s")=="[C]"and info(value,"n")==name
end
local STANDIN_MAKERS={
getfenv=getfenvStandIn,
setfenv=setfenvStandIn,
error=errorStandIn,
traceback=tracebackStandIn,
info=infoStandIn,
}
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
local function adaptFenv(name,value)
local known=standIns[value]
if known~=nil then
return known
elseif name=="debug"then
if type(value)~="table"then
return value
end
local traceback,getInfo=rawget(value,"traceback"),rawget(value,"info")
local swapTraceback,swapInfo=isBuiltin(traceback,"traceback"),isBuiltin(getInfo,"info")
if not swapTraceback and not swapInfo then
return value
end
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
return copy
elseif not isBuiltin(value,name)then
return value
end
return standInFor(name,value)
end
local FENV_NAMES={getfenv=true,setfenv=true,error=true,debug=true}
local function adoptEnvironment(env)
if type(env)~="table"or table.isfrozen(env)then
return env
end
for name in FENV_NAMES do
local value=rawget(env,name)
if value~=nil then
local standIn=adaptFenv(name,value)
if standIn~=value then
rawset(env,name,standIn)
end
end
end
return env
end
local ARITHMETIC={
["+"]=function(a,b)return a+b end,
["-"]=function(a,b)return a-b end,
["*"]=function(a,b)return a*b end,
["/"]=function(a,b)return a/b end,
["//"]=function(a,b)return a//b end,
["%"]=function(a,b)return a%b end,
["^"]=function(a,b)return a^b end,
[".."]=function(a,b)return a..b end,
}
local function getIterator(f,s,c)
if type(f)=="table"then
local mt=getmetatable(f)
if type(mt)=="table"then
if mt.__iter then
return mt.__iter(f)
elseif mt.__call then
return f,s,c
end
end
return next,f,nil
end
return f,s,c
end
local function newCompiler(chunkName)
local compileExpr,compileMulti,compileBlock,compileFunction
local envIndex=1
local function mark(fn,line)
local old=SITES[fn]
if line and(old==nil or old==true)then
SITES[fn]=chunkName..":"..line
elseif old==nil then
SITES[fn]=true
end
return fn
end
local function localSlot(node)
if node.k=="LocalVar"and not node.var.captured then
return node.var.slot
end
return nil
end
local function compileList(nodes)
local n= #nodes
local items={}
for i,node in nodes do
items[i]=if i==n then compileMulti(node)else compileExpr(node)
end
if n>0 and isMultiValue(nodes[n])then
local last=items[n]
if n==1 then
return function(r)
local values=pack(last(r))
return values,values.n
end
end
local fixed=n-1
return function(r)
local values=create(n)
for i=1,fixed do
values[i]=items[i](r)
end
local rest=pack(last(r))
local restCount=rest.n
for j=1,restCount do
values[fixed+j]=rest[j]
end
return values,fixed+restCount
end
end
if n==0 then
return function()
return NO_VALUES,0
end
end
local template=create(n,false)
local localIndex,localSlots,exprIndex,exprs={},{},{},{}
for i,node in nodes do
local slot=localSlot(node)
if slot then
localIndex[ #localIndex+1],localSlots[ #localSlots+1]=i,slot
elseif node.k=="Const"then
template[i]=node.value
else
exprIndex[ #exprIndex+1],exprs[ #exprs+1]=i,items[i]
end
end
local localCount,exprCount= #localIndex,#exprs
if exprCount==0 and localCount==n then
return function(r)
local values=create(n)
for i=1,n do
values[i]=r[localSlots[i]]
end
return values,n
end
elseif exprCount==0 then
return function(r)
local values=clone(template)
for j=1,localCount do
values[localIndex[j]]=r[localSlots[j]]
end
return values,n
end
elseif exprCount<n then
return function(r)
local values=clone(template)
for j=1,localCount do
values[localIndex[j]]=r[localSlots[j]]
end
for j=1,exprCount do
values[exprIndex[j]]=exprs[j](r)
end
return values,n
end
end
local i1,i2,i3,i4,i5,i6,i7,i8=unpack(items,1,8)
if n==1 then
return function(r)
return{(i1(r))},1
end
elseif n==2 then
return function(r)
return{i1(r),i2(r)},2
end
elseif n==3 then
return function(r)
return{i1(r),i2(r),i3(r)},3
end
elseif n==4 then
return function(r)
return{i1(r),i2(r),i3(r),i4(r)},4
end
elseif n==5 then
return function(r)
return{i1(r),i2(r),i3(r),i4(r),i5(r)},5
end
elseif n==6 then
return function(r)
return{i1(r),i2(r),i3(r),i4(r),i5(r),i6(r)},6
end
elseif n==7 then
return function(r)
return{i1(r),i2(r),i3(r),i4(r),i5(r),i6(r),i7(r)},7
end
elseif n==8 then
return function(r)
return{i1(r),i2(r),i3(r),i4(r),i5(r),i6(r),i7(r),i8(r)},8
end
end
return function(r)
local values=create(n)
for i=1,n do
values[i]=items[i](r)
end
return values,n
end
end
local function storeMulti(slots,e)
local count= #slots
local s1,s2,s3,s4,s5,s6,s7,s8,s9,s10,s11,s12=unpack(slots,1,12)
if count==2 then
return function(r)
r[s1],r[s2]=e(r)
end
elseif count==3 then
return function(r)
r[s1],r[s2],r[s3]=e(r)
end
elseif count==4 then
return function(r)
r[s1],r[s2],r[s3],r[s4]=e(r)
end
elseif count==5 then
return function(r)
r[s1],r[s2],r[s3],r[s4],r[s5]=e(r)
end
elseif count==6 then
return function(r)
r[s1],r[s2],r[s3],r[s4],r[s5],r[s6]=e(r)
end
elseif count==7 then
return function(r)
r[s1],r[s2],r[s3],r[s4],r[s5],r[s6],r[s7]=e(r)
end
elseif count==8 then
return function(r)
r[s1],r[s2],r[s3],r[s4],r[s5],r[s6],r[s7],r[s8]=e(r)
end
elseif count==9 then
return function(r)
r[s1],r[s2],r[s3],r[s4],r[s5],r[s6],r[s7],r[s8],r[s9]=e(r)
end
elseif count==10 then
return function(r)
r[s1],r[s2],r[s3],r[s4],r[s5],r[s6],r[s7],r[s8],r[s9],r[s10]=e(r)
end
elseif count==11 then
return function(r)
r[s1],r[s2],r[s3],r[s4],r[s5],r[s6],r[s7],r[s8],r[s9],r[s10],r[s11]=e(r)
end
elseif count==12 then
return function(r)
r[s1],r[s2],r[s3],r[s4],r[s5],r[s6],r[s7],r[s8],r[s9],r[s10],r[s11],r[s12]=e(r)
end
end
return function(r)
local values={e(r)}
for i=1,count do
r[slots[i]]=values[i]
end
end
end
local function storeEach(slots,exprs)
local count= #slots
local s1,s2,s3,s4,s5,s6=unpack(slots,1,6)
local e1,e2,e3,e4,e5,e6=unpack(exprs,1,6)
if count==2 then
return function(r)
r[s1],r[s2]=e1(r),(e2(r))
end
elseif count==3 then
return function(r)
r[s1],r[s2],r[s3]=e1(r),e2(r),(e3(r))
end
elseif count==4 then
return function(r)
r[s1],r[s2],r[s3],r[s4]=e1(r),e2(r),e3(r),(e4(r))
end
elseif count==5 then
return function(r)
r[s1],r[s2],r[s3],r[s4],r[s5]=e1(r),e2(r),e3(r),e4(r),(e5(r))
end
end
return function(r)
r[s1],r[s2],r[s3],r[s4],r[s5],r[s6]=e1(r),e2(r),e3(r),e4(r),e5(r),(e6(r))
end
end
local function plainSlots(vars)
local slots={}
for i,var in vars do
if var.captured then
return nil
end
slots[i]=var.slot
end
return slots
end
local function simpleIndex(node)
if node.k~="Index"then
return nil
end
local tableSlot,keySlot=localSlot(node.obj),localSlot(node.key)
if tableSlot and keySlot then
return 1,tableSlot,keySlot
elseif tableSlot and node.key.k=="Const"then
return 2,tableSlot,node.key.value
elseif node.obj.k=="Upvalue"and keySlot then
return 3,node.obj.index,keySlot
end
return nil
end
local function compileIndex(node)
local objNode,keyNode=node.obj,node.key
local objSlot=localSlot(objNode)
if keyNode.k=="Const"then
local key=keyNode.value
if objSlot then
return function(r)
return r[objSlot][key]
end
elseif objNode.k=="Global"and not FENV_NAMES[objNode.name]then
local name,ei=objNode.name,envIndex
return function(r)
return r[UPVALUES][ei][name][key]
end
elseif objNode.k=="Upvalue"then
local index=objNode.index
return function(r)
return r[UPVALUES][index][1][key]
end
elseif objNode.k=="LocalVar"then
local slot=objNode.var.slot
return function(r)
return r[slot][1][key]
end
end
local obj=compileExpr(objNode)
return function(r)
return obj(r)[key]
end
end
local keySlot=localSlot(keyNode)
if objSlot and keySlot then
return function(r)
return r[objSlot][r[keySlot]]
end
elseif objSlot then
local kind,a,b=simpleIndex(keyNode)
if kind==1 then
return function(r)
return r[objSlot][r[a][r[b]]]
end
elseif kind==2 then
return function(r)
return r[objSlot][r[a][b]]
end
elseif kind==3 then
return function(r)
return r[objSlot][r[UPVALUES][a][1][r[b]]]
end
end
local key=compileExpr(keyNode)
return function(r)
return r[objSlot][key(r)]
end
elseif objNode.k=="Upvalue"then
local index=objNode.index
if keySlot then
return function(r)
return r[UPVALUES][index][1][r[keySlot]]
end
end
local key=compileExpr(keyNode)
return function(r)
return r[UPVALUES][index][1][key(r)]
end
end
local obj,key=compileExpr(objNode),compileExpr(keyNode)
return function(r)
return obj(r)[key(r)]
end
end
local function compileCall(node)
local argNodes=node.args
local n= #argNodes
local a1,a2,a3,collect
if n>3 then
collect=compileList(argNodes)
else
local args={}
for i,arg in argNodes do
args[i]=if i==n then compileMulti(arg)else compileExpr(arg)
end
a1,a2,a3=args[1],args[2],args[3]
end
if node.k=="Method"then
local name=node.name
local objSlot=localSlot(node.obj)
if n>=1 and n<=3 and not allSimple(argNodes)then
local spread=isMultiValue(argNodes[n])
if objSlot then
if spread then
if n==1 then
return function(r)
return invoke(r[objSlot],name,a1(r))
end
elseif n==2 then
return function(r)
return invoke(r[objSlot],name,a1(r),a2(r))
end
elseif n==3 then
return function(r)
return invoke(r[objSlot],name,a1(r),a2(r),a3(r))
end
end
end
if n==1 then
return function(r)
local o=r[objSlot]
local v1=a1(r)
local f=o[name]
CALLEE=f
return f(o,v1)
end
elseif n==2 then
return function(r)
local o=r[objSlot]
local v1=a1(r)
local v2=a2(r)
local f=o[name]
CALLEE=f
return f(o,v1,v2)
end
elseif n==3 then
return function(r)
local o=r[objSlot]
local v1=a1(r)
local v2=a2(r)
local v3=a3(r)
local f=o[name]
CALLEE=f
return f(o,v1,v2,v3)
end
end
else
local obj=compileExpr(node.obj)
if spread then
if n==1 then
return function(r)
return invoke(obj(r),name,a1(r))
end
elseif n==2 then
return function(r)
return invoke(obj(r),name,a1(r),a2(r))
end
elseif n==3 then
return function(r)
return invoke(obj(r),name,a1(r),a2(r),a3(r))
end
end
end
if n==1 then
return function(r)
local o=obj(r)
local v1=a1(r)
local f=o[name]
CALLEE=f
return f(o,v1)
end
elseif n==2 then
return function(r)
local o=obj(r)
local v1=a1(r)
local v2=a2(r)
local f=o[name]
CALLEE=f
return f(o,v1,v2)
end
elseif n==3 then
return function(r)
local o=obj(r)
local v1=a1(r)
local v2=a2(r)
local v3=a3(r)
local f=o[name]
CALLEE=f
return f(o,v1,v2,v3)
end
end
end
end
if objSlot and n<=3 then
if n==0 then
return function(r)
local o=r[objSlot]
local f=o[name]
CALLEE=f
return f(o)
end
elseif n==1 then
return function(r)
local o=r[objSlot]
local f=o[name]
CALLEE=f
return f(o,a1(r))
end
elseif n==2 then
return function(r)
local o=r[objSlot]
local f=o[name]
CALLEE=f
return f(o,a1(r),a2(r))
end
end
return function(r)
local o=r[objSlot]
local f=o[name]
CALLEE=f
return f(o,a1(r),a2(r),a3(r))
end
end
local obj=compileExpr(node.obj)
if n==0 then
return function(r)
local o=obj(r)
local f=o[name]
CALLEE=f
return f(o)
end
elseif n==1 then
return function(r)
local o=obj(r)
local f=o[name]
CALLEE=f
return f(o,a1(r))
end
elseif n==2 then
return function(r)
local o=obj(r)
local f=o[name]
CALLEE=f
return f(o,a1(r),a2(r))
end
elseif n==3 then
return function(r)
local o=obj(r)
local f=o[name]
CALLEE=f
return f(o,a1(r),a2(r),a3(r))
end
end
if objSlot and n<=12 then
local slots,allLocals={},true
for i,arg in argNodes do
local slot=localSlot(arg)
if not slot then
allLocals=false
break
end
slots[i]=slot
end
if allLocals then
local s1,s2,s3,s4,s5,s6,s7,s8,s9,s10,s11,s12=unpack(slots,1,12)
if n==4 then
return function(r)
local o=r[objSlot]
local f=o[name]
CALLEE=f
return f(o,r[s1],r[s2],r[s3],r[s4])
end
elseif n==5 then
return function(r)
local o=r[objSlot]
local f=o[name]
CALLEE=f
return f(o,r[s1],r[s2],r[s3],r[s4],r[s5])
end
elseif n==6 then
return function(r)
local o=r[objSlot]
local f=o[name]
CALLEE=f
return f(o,r[s1],r[s2],r[s3],r[s4],r[s5],r[s6])
end
elseif n==7 then
return function(r)
local o=r[objSlot]
local f=o[name]
CALLEE=f
return f(o,r[s1],r[s2],r[s3],r[s4],r[s5],r[s6],r[s7])
end
elseif n==8 then
return function(r)
local o=r[objSlot]
local f=o[name]
CALLEE=f
return f(o,r[s1],r[s2],r[s3],r[s4],r[s5],r[s6],r[s7],r[s8])
end
elseif n==9 then
return function(r)
local o=r[objSlot]
local f=o[name]
CALLEE=f
return f(o,r[s1],r[s2],r[s3],r[s4],r[s5],r[s6],r[s7],r[s8],r[s9])
end
elseif n==10 then
return function(r)
local o=r[objSlot]
local f=o[name]
CALLEE=f
return f(o,r[s1],r[s2],r[s3],r[s4],r[s5],r[s6],r[s7],r[s8],r[s9],r[s10])
end
elseif n==11 then
return function(r)
local o=r[objSlot]
local f=o[name]
CALLEE=f
return f(o,r[s1],r[s2],r[s3],r[s4],r[s5],r[s6],r[s7],r[s8],r[s9],r[s10],r[s11])
end
elseif n==12 then
return function(r)
local o=r[objSlot]
local f=o[name]
CALLEE=f
return f(o,r[s1],r[s2],r[s3],r[s4],r[s5],r[s6],r[s7],r[s8],r[s9],r[s10],r[s11],r[s12])
end
end
end
end
if objSlot then
return function(r)
local o=r[objSlot]
local values,count=collect(r)
local f=o[name]
CALLEE=f
return f(o,unpack(values,1,count))
end
end
return function(r)
local o=obj(r)
local values,count=collect(r)
local f=o[name]
CALLEE=f
return f(o,unpack(values,1,count))
end
end
local fnNode=node.fn
local fnSlot=localSlot(fnNode)
if fnNode.k=="Global"and n<=3 and not FENV_NAMES[fnNode.name]then
local name,ei=fnNode.name,envIndex
if n==0 then
return function(r)
local f=r[UPVALUES][ei][name]
CALLEE=f
return f()
end
elseif n==1 then
return function(r)
local f=r[UPVALUES][ei][name]
CALLEE=f
return f(a1(r))
end
elseif n==2 then
return function(r)
local f=r[UPVALUES][ei][name]
CALLEE=f
return f(a1(r),a2(r))
end
end
return function(r)
local f=r[UPVALUES][ei][name]
CALLEE=f
return f(a1(r),a2(r),a3(r))
end
elseif fnSlot and n<=3 then
if n==0 then
return function(r)
local f=r[fnSlot]
CALLEE=f
return f()
end
elseif n==1 then
return function(r)
local f=r[fnSlot]
CALLEE=f
return f(a1(r))
end
elseif n==2 then
return function(r)
local f=r[fnSlot]
CALLEE=f
return f(a1(r),a2(r))
end
end
return function(r)
local f=r[fnSlot]
CALLEE=f
return f(a1(r),a2(r),a3(r))
end
end
if fnNode.k=="Upvalue"and n<=3 then
local index=fnNode.index
if n==0 then
return function(r)
local f=r[UPVALUES][index][1]
CALLEE=f
return f()
end
elseif n==1 then
local s1=localSlot(argNodes[1])
if s1 then
return function(r)
local f=r[UPVALUES][index][1]
CALLEE=f
return f(r[s1])
end
end
return function(r)
local f=r[UPVALUES][index][1]
CALLEE=f
return f(a1(r))
end
elseif n==2 then
local s1,s2=localSlot(argNodes[1]),localSlot(argNodes[2])
local second=argNodes[2]
if second.k=="Const"then
local c=second.value
if s1 then
return function(r)
local f=r[UPVALUES][index][1]
CALLEE=f
return f(r[s1],c)
end
end
return function(r)
local f=r[UPVALUES][index][1]
CALLEE=f
return f(a1(r),c)
end
elseif s1 and s2 then
return function(r)
local f=r[UPVALUES][index][1]
CALLEE=f
return f(r[s1],r[s2])
end
elseif s1 then
return function(r)
local f=r[UPVALUES][index][1]
CALLEE=f
return f(r[s1],a2(r))
end
elseif s2 then
return function(r)
local f=r[UPVALUES][index][1]
CALLEE=f
return f(a1(r),r[s2])
end
end
return function(r)
local f=r[UPVALUES][index][1]
CALLEE=f
return f(a1(r),a2(r))
end
end
return function(r)
local f=r[UPVALUES][index][1]
CALLEE=f
return f(a1(r),a2(r),a3(r))
end
end
if fnNode.k=="Index"and fnNode.key.k=="Const"and n>=1 and n<=3 then
local key=fnNode.key.value
local tableSlot=localSlot(fnNode.obj)
if tableSlot then
local s1=localSlot(argNodes[1])
if n==1 then
if s1 then
return function(r)
local f=r[tableSlot][key]
CALLEE=f
return f(r[s1])
end
end
return function(r)
local f=r[tableSlot][key]
CALLEE=f
return f(a1(r))
end
elseif n==2 then
local s2=localSlot(argNodes[2])
if s1 and s2 then
return function(r)
local f=r[tableSlot][key]
CALLEE=f
return f(r[s1],r[s2])
end
elseif s1 then
return function(r)
local f=r[tableSlot][key]
CALLEE=f
return f(r[s1],a2(r))
end
end
return function(r)
local f=r[tableSlot][key]
CALLEE=f
return f(a1(r),a2(r))
end
end
return function(r)
local f=r[tableSlot][key]
CALLEE=f
return f(a1(r),a2(r),a3(r))
end
elseif fnNode.obj.k=="Upvalue"then
local index=fnNode.obj.index
if n==1 then
return function(r)
local f=r[UPVALUES][index][1][key]
CALLEE=f
return f(a1(r))
end
elseif n==2 then
return function(r)
local f=r[UPVALUES][index][1][key]
CALLEE=f
return f(a1(r),a2(r))
end
end
return function(r)
local f=r[UPVALUES][index][1][key]
CALLEE=f
return f(a1(r),a2(r),a3(r))
end
end
end
local fn=compileExpr(fnNode)
if n==0 then
return function(r)
local f=fn(r)
CALLEE=f
return f()
end
elseif n==1 then
return function(r)
local f=fn(r)
CALLEE=f
return f(a1(r))
end
elseif n==2 then
return function(r)
local f=fn(r)
CALLEE=f
return f(a1(r),a2(r))
end
elseif n==3 then
return function(r)
local f=fn(r)
CALLEE=f
return f(a1(r),a2(r),a3(r))
end
end
return function(r)
local f=fn(r)
local values,count=collect(r)
CALLEE=f
return f(unpack(values,1,count))
end
end
local function joinParts(parts,from,n)
local count=n-from+1
local a,b,c,d,e,f=parts[from],parts[from+1],parts[from+2],parts[from+3],parts[from+4],parts[from+5]
if count==2 then
return function(r)return a(r)..b(r)end
elseif count==3 then
return function(r)return a(r)..b(r)..c(r)end
elseif count==4 then
return function(r)return a(r)..b(r)..c(r)..d(r)end
elseif count==5 then
return function(r)return a(r)..b(r)..c(r)..d(r)..e(r)end
elseif count==6 then
return function(r)return a(r)..b(r)..c(r)..d(r)..e(r)..f(r)end
end
local rest=joinParts(parts,from+5,n)
return function(r)return a(r)..b(r)..c(r)..d(r)..e(r)..rest(r)end
end
local function compileConcatChain(node)
local parts,n={},0
local last=node
while node.k=="Binary"and node.op==".."do
n+=1
parts[n]=compileExpr(node.left)
last=node
node=node.right
end
n+=1
parts[n]=compileExpr(node)
local fn
if n<=48 then
fn=joinParts(parts,1,n)
else
fn=function(r)
local values,plain=table.create(n),true
for i=1,n do
local value=parts[i](r)
values[i]=value
if plain then
local kind=type(value)
plain=kind=="string"or kind=="number"
end
end
if plain then
return concat(values,"",1,n)
end
local joined=values[n]
for i=n-1,1,-1 do
joined=values[i]..joined
end
return joined
end
end
return mark(fn,last.line)
end
local function compileBinary(node)
local op,left,right=node.op,node.left,node.right
if op=="and"then
local a,b=compileExpr(left),compileExpr(right)
return function(r)
return a(r)and b(r)
end
elseif op=="or"then
local a,b=compileExpr(left),compileExpr(right)
return function(r)
return a(r)or b(r)
end
elseif op==".."and right.k=="Binary"and right.op==".."then
return compileConcatChain(node)
end
local callNode,callOnRight=nil,false
if right.k=="Call"and#right.args>=1 and#right.args<=2 then
callNode,callOnRight=right,true
elseif left.k=="Call"and#left.args>=1 and#left.args<=2 then
callNode=left
end
if callNode and(op=="+"or op=="-"or op=="*"or op=="/"or op=="..")then
local other=compileExpr(if callOnRight then left else right)
local fn=compileExpr(callNode.fn)
local args=callNode.args
if#args==1 then
local a1=compileMulti(args[1])
if callOnRight then
if op=="+"then return function(r)local x=other(r)local f=fn(r)CALLEE=f return x+f(a1(r))end
elseif op=="-"then return function(r)local x=other(r)local f=fn(r)CALLEE=f return x-f(a1(r))end
elseif op=="*"then return function(r)local x=other(r)local f=fn(r)CALLEE=f return x*f(a1(r))end
elseif op=="/"then return function(r)local x=other(r)local f=fn(r)CALLEE=f return x/f(a1(r))end
elseif op==".."then return function(r)local x=other(r)local f=fn(r)CALLEE=f return x..f(a1(r))end
end
end
if op=="+"then return function(r)local f=fn(r)CALLEE=f local y=f(a1(r))return y+other(r)end
elseif op=="-"then return function(r)local f=fn(r)CALLEE=f local y=f(a1(r))return y-other(r)end
elseif op=="*"then return function(r)local f=fn(r)CALLEE=f local y=f(a1(r))return y*other(r)end
elseif op=="/"then return function(r)local f=fn(r)CALLEE=f local y=f(a1(r))return y/other(r)end
elseif op==".."then return function(r)local f=fn(r)CALLEE=f local y=f(a1(r))return y..other(r)end
end
end
local a1,a2=compileExpr(args[1]),compileMulti(args[2])
if callOnRight then
if op=="+"then return function(r)local x=other(r)local f=fn(r)CALLEE=f return x+f(a1(r),a2(r))end
elseif op=="-"then return function(r)local x=other(r)local f=fn(r)CALLEE=f return x-f(a1(r),a2(r))end
elseif op=="*"then return function(r)local x=other(r)local f=fn(r)CALLEE=f return x*f(a1(r),a2(r))end
elseif op=="/"then return function(r)local x=other(r)local f=fn(r)CALLEE=f return x/f(a1(r),a2(r))end
elseif op==".."then return function(r)local x=other(r)local f=fn(r)CALLEE=f return x..f(a1(r),a2(r))end
end
end
if op=="+"then return function(r)local f=fn(r)CALLEE=f local y=f(a1(r),a2(r))return y+other(r)end
elseif op=="-"then return function(r)local f=fn(r)CALLEE=f local y=f(a1(r),a2(r))return y-other(r)end
elseif op=="*"then return function(r)local f=fn(r)CALLEE=f local y=f(a1(r),a2(r))return y*other(r)end
elseif op=="/"then return function(r)local f=fn(r)CALLEE=f local y=f(a1(r),a2(r))return y/other(r)end
elseif op==".."then return function(r)local f=fn(r)CALLEE=f local y=f(a1(r),a2(r))return y..other(r)end
end
end
local s,t=localSlot(left),localSlot(right)
local rightIsConst=right.k=="Const"
if s and rightIsConst then
local c=right.value
if op=="+"then return function(r)return r[s]+c end
elseif op=="-"then return function(r)return r[s]-c end
elseif op=="*"then return function(r)return r[s]*c end
elseif op=="/"then return function(r)return r[s]/c end
elseif op=="//"then return function(r)return r[s]//c end
elseif op=="%"then return function(r)return r[s]%c end
elseif op=="^"then return function(r)return r[s]^c end
elseif op==".."then return function(r)return r[s]..c end
elseif op=="=="then return function(r)return r[s]==c end
elseif op=="~="then return function(r)return r[s]~=c end
elseif op=="<"then return function(r)return r[s]<c end
elseif op=="<="then return function(r)return r[s]<=c end
elseif op==">"then return function(r)return r[s]>c end
elseif op==">="then return function(r)return r[s]>=c end
end
elseif s and t then
if op=="+"then return function(r)return r[s]+r[t]end
elseif op=="-"then return function(r)return r[s]-r[t]end
elseif op=="*"then return function(r)return r[s]*r[t]end
elseif op=="/"then return function(r)return r[s]/r[t]end
elseif op=="//"then return function(r)return r[s]//r[t]end
elseif op=="%"then return function(r)return r[s]%r[t]end
elseif op=="^"then return function(r)return r[s]^r[t]end
elseif op==".."then return function(r)return r[s]..r[t]end
elseif op=="=="then return function(r)return r[s]==r[t]end
elseif op=="~="then return function(r)return r[s]~=r[t]end
elseif op=="<"then return function(r)return r[s]<r[t]end
elseif op=="<="then return function(r)return r[s]<=r[t]end
elseif op==">"then return function(r)return r[s]>r[t]end
elseif op==">="then return function(r)return r[s]>=r[t]end
end
elseif s then
local b=compileExpr(right)
if op=="+"then return function(r)return r[s]+b(r)end
elseif op=="-"then return function(r)return r[s]-b(r)end
elseif op=="*"then return function(r)return r[s]*b(r)end
elseif op=="/"then return function(r)return r[s]/b(r)end
elseif op=="//"then return function(r)return r[s]//b(r)end
elseif op=="%"then return function(r)return r[s]%b(r)end
elseif op=="^"then return function(r)return r[s]^b(r)end
elseif op==".."then return function(r)return r[s]..b(r)end
elseif op=="=="then return function(r)return r[s]==b(r)end
elseif op=="~="then return function(r)return r[s]~=b(r)end
elseif op=="<"then return function(r)return r[s]<b(r)end
elseif op=="<="then return function(r)return r[s]<=b(r)end
elseif op==">"then return function(r)return r[s]>b(r)end
elseif op==">="then return function(r)return r[s]>=b(r)end
end
end
local a=compileExpr(left)
if rightIsConst then
local c=right.value
if op=="+"then return function(r)return a(r)+c end
elseif op=="-"then return function(r)return a(r)-c end
elseif op=="*"then return function(r)return a(r)*c end
elseif op=="/"then return function(r)return a(r)/c end
elseif op=="//"then return function(r)return a(r)//c end
elseif op=="%"then return function(r)return a(r)%c end
elseif op=="^"then return function(r)return a(r)^c end
elseif op==".."then return function(r)return a(r)..c end
elseif op=="=="then return function(r)return a(r)==c end
elseif op=="~="then return function(r)return a(r)~=c end
elseif op=="<"then return function(r)return a(r)<c end
elseif op=="<="then return function(r)return a(r)<=c end
elseif op==">"then return function(r)return a(r)>c end
elseif op==">="then return function(r)return a(r)>=c end
end
elseif t then
if op=="+"then return function(r)return a(r)+r[t]end
elseif op=="-"then return function(r)return a(r)-r[t]end
elseif op=="*"then return function(r)return a(r)*r[t]end
elseif op=="/"then return function(r)return a(r)/r[t]end
elseif op=="//"then return function(r)return a(r)//r[t]end
elseif op=="%"then return function(r)return a(r)%r[t]end
elseif op=="^"then return function(r)return a(r)^r[t]end
elseif op==".."then return function(r)return a(r)..r[t]end
elseif op=="=="then return function(r)return a(r)==r[t]end
elseif op=="~="then return function(r)return a(r)~=r[t]end
elseif op=="<"then return function(r)return a(r)<r[t]end
elseif op=="<="then return function(r)return a(r)<=r[t]end
elseif op==">"then return function(r)return a(r)>r[t]end
elseif op==">="then return function(r)return a(r)>=r[t]end
end
end
local b=compileExpr(right)
if op=="+"then return function(r)return a(r)+b(r)end
elseif op=="-"then return function(r)return a(r)-b(r)end
elseif op=="*"then return function(r)return a(r)*b(r)end
elseif op=="/"then return function(r)return a(r)/b(r)end
elseif op=="//"then return function(r)return a(r)//b(r)end
elseif op=="%"then return function(r)return a(r)%b(r)end
elseif op=="^"then return function(r)return a(r)^b(r)end
elseif op==".."then return function(r)return a(r)..b(r)end
elseif op=="=="then return function(r)return a(r)==b(r)end
elseif op=="~="then return function(r)return a(r)~=b(r)end
elseif op=="<"then return function(r)return a(r)<b(r)end
elseif op=="<="then return function(r)return a(r)<=b(r)end
elseif op==">"then return function(r)return a(r)>b(r)end
elseif op==">="then return function(r)return a(r)>=b(r)end
end
error("unknown operator "..tostring(op))
end
local function compileTable(node)
local items=node.items
local count= #items
if count==0 then
return function()
return{}
end
end
local keys,constKeys,values={},{},{}
local allPositional,allConstKeys=true,true
for i,item in items do
local key=item.key
if key then
allPositional=false
if key.k=="Const"and key.value~=nil and key.value==key.value then
constKeys[i]=key.value
else
allConstKeys=false
keys[i]=compileExpr(key)
end
else
allConstKeys=false
end
values[i]=if i==count and not key then compileMulti(item.value)else compileExpr(item.value)
end
local lastSpreads=not items[count].key and isMultiValue(items[count].value)
local template=nil
if not allPositional and clone and clear then
local arrayCount,hashCount,sequence=0,0,0
for i,item in items do
if not item.key then
arrayCount+=1
else
hashCount+=1
if constKeys[i]==sequence+1 then
sequence+=1
end
end
end
if lastSpreads then
arrayCount-=1
end
if arrayCount==0 and sequence>0 then
arrayCount,hashCount=sequence,hashCount-sequence
end
if hashCount<=4096 then
template=sizedTable(arrayCount,hashCount)
end
end
if allConstKeys and template then
return function(r)
local t=clone(template)
for i=1,count do
t[constKeys[i]]=values[i](r)
end
return t
end
end
if allPositional and not lastSpreads then
return function(r)
local t=create(count)
for i=1,count do
t[i]=values[i](r)
end
return t
end
end
return function(r)
local t=if template then clone(template)else{}
local index=0
for i=1,count do
local constKey,key=constKeys[i],keys[i]
if constKey~=nil then
t[constKey]=values[i](r)
elseif key then
t[key(r)]=values[i](r)
elseif i==count and lastSpreads then
local rest=pack(values[i](r))
for j=1,rest.n do
t[index+j]=rest[j]
end
else
index+=1
t[index]=values[i](r)
end
end
return t
end
end
local function compileExprRaw(node)
local k=node.k
if k=="Const"then
local value=node.value
return function()
return value
end
elseif k=="LocalVar"then
local slot=node.var.slot
if node.var.captured then
return function(r)
return r[slot][1]
end
end
return function(r)
return r[slot]
end
elseif k=="Upvalue"then
local index=node.index
return function(r)
return r[UPVALUES][index][1]
end
elseif k=="Global"then
local name,ei=node.name,envIndex
if FENV_NAMES[name]then
return function(r)
return adaptFenv(name,r[UPVALUES][ei][name])
end
end
return function(r)
return r[UPVALUES][ei][name]
end
elseif k=="Index"then
return compileIndex(node)
elseif k=="Call"or k=="Method"then
return compileCall(node)
elseif k=="Vararg"then
return function(r)
return r[VARARGS][1]
end
elseif k=="Function"then
return compileFunction(node)
elseif k=="Paren"then
local inner=node.inner
if isMultiValue(inner)then
local e=compileExpr(inner)
return function(r)
return(e(r))
end
end
return compileExpr(inner)
elseif k=="Binary"then
return compileBinary(node)
elseif k=="Unary"then
local e=compileExpr(node.operand)
if node.op=="not"then
return function(r)
return not e(r)
end
elseif node.op=="-"then
return function(r)
return-e(r)
end
elseif node.op=="#"then
return function(r)
return#e(r)
end
end
error("unknown operator "..tostring(node.op))
elseif k=="Table"then
return compileTable(node)
elseif k=="IfExpr"then
local conds,values={},{}
for i,cond in node.conds do
conds[i]=compileExpr(cond)
values[i]=compileExpr(node.values[i])
end
local elseValue=compileExpr(node.elseValue)
local n= #conds
if n==1 then
local cond,value=conds[1],values[1]
return function(r)
if cond(r)then
return(value(r))
end
return(elseValue(r))
end
end
return function(r)
for i=1,n do
if conds[i](r)then
return(values[i](r))
end
end
return(elseValue(r))
end
elseif k=="Interpolated"then
local strings,exprs=node.strings,{}
for i,e in node.exprs do
exprs[i]=compileExpr(e)
end
local n= #exprs
if n==1 then
local before,e,after=strings[1],exprs[1],strings[2]
return function(r)
return before..tostring((e(r)))..after
end
end
return function(r)
local parts={strings[1]}
for i=1,n do
parts[2*i]=tostring((exprs[i](r)))
parts[2*i+1]=strings[i+1]
end
return concat(parts)
end
end
error("unknown expression "..tostring(k))
end
compileExpr=function(node)
return mark(compileExprRaw(node),node.line)
end
compileMulti=function(node)
if node.k=="Vararg"then
return function(r)
local va=r[VARARGS]
return unpack(va,1,va.n)
end
end
return compileExpr(node)
end
local function localDeclarer(var)
local slot=var.slot
if var.captured then
return function(r,value)
r[slot]={value}
end
end
return function(r,value)
r[slot]=value
end
end
local function variableAssigner(target)
if target.k=="LocalVar"then
local slot=target.var.slot
if target.var.captured then
return function(r,value)
r[slot][1]=value
end
end
return function(r,value)
r[slot]=value
end
elseif target.k=="Upvalue"then
local index=target.index
return function(r,value)
r[UPVALUES][index][1]=value
end
end
local name,ei=target.name,envIndex
return function(r,value)
r[UPVALUES][ei][name]=value
end
end
local function compileLocal(node)
local vars,exprs=node.vars,node.exprs
if#vars==1 and#exprs<=1 then
local slot,captured=vars[1].slot,vars[1].captured
if#exprs==0 then
if captured then
return function(r)
r[slot]={}
end
end
return function(r)
r[slot]=nil
end
end
local valueNode=exprs[1]
if not captured and valueNode.k=="Call"and#valueNode.args<=2 then
local fn,args=compileExpr(valueNode.fn),valueNode.args
if#args==0 then
return mark(function(r)
local f=fn(r)
CALLEE=f
r[slot]=f()
end,valueNode.line)
elseif#args==1 then
local a1=compileMulti(args[1])
return mark(function(r)
local f=fn(r)
CALLEE=f
r[slot]=f(a1(r))
end,valueNode.line)
end
local a1,a2=compileExpr(args[1]),compileMulti(args[2])
return mark(function(r)
local f=fn(r)
CALLEE=f
r[slot]=f(a1(r),a2(r))
end,valueNode.line)
end
local e=compileExpr(valueNode)
if captured then
return function(r)
r[slot]={(e(r))}
end
end
local kind,a,b=simpleIndex(valueNode)
if kind==1 then
return mark(function(r)r[slot]=r[a][r[b]]end,valueNode.line)
elseif kind==2 then
return mark(function(r)r[slot]=r[a][b]end,valueNode.line)
elseif kind==3 then
return mark(function(r)r[slot]=r[UPVALUES][a][1][r[b]]end,valueNode.line)
end
return function(r)
r[slot]=e(r)
end
end
local count= #vars
local slots=plainSlots(vars)
if slots and#exprs==1 and isMultiValue(exprs[1])then
return mark(storeMulti(slots,compileMulti(exprs[1])),exprs[1].line)
elseif slots and#exprs==count and count<=6 and not isMultiValue(exprs[count])then
local each={}
for i,e in exprs do
each[i]=compileExpr(e)
end
return storeEach(slots,each)
end
local list=compileList(exprs)
if slots then
return function(r)
local values=list(r)
for i=1,count do
r[slots[i]]=values[i]
end
end
end
local declarers={}
for i,var in vars do
declarers[i]=localDeclarer(var)
end
return function(r)
local values=list(r)
for i=1,count do
declarers[i](r,values[i])
end
end
end
local function compileAssign(node)
local targets,exprs=node.targets,node.exprs
if#targets==1 and#exprs==1 then
local target=targets[1]
local value=compileExpr(exprs[1])
if target.k=="Index"then
local objSlot,keySlot=localSlot(target.obj),localSlot(target.key)
if objSlot and target.key.k=="Const"then
local key=target.key.value
return function(r)
r[objSlot][key]=value(r)
end
elseif objSlot and keySlot then
return function(r)
r[objSlot][r[keySlot]]=value(r)
end
elseif objSlot then
local kind,a,b=simpleIndex(target.key)
if kind==1 then
return function(r)
r[objSlot][r[a][r[b]]]=value(r)
end
elseif kind==2 then
return function(r)
r[objSlot][r[a][b]]=value(r)
end
elseif kind==3 then
return function(r)
r[objSlot][r[UPVALUES][a][1][r[b]]]=value(r)
end
end
local key=compileExpr(target.key)
return function(r)
r[objSlot][key(r)]=value(r)
end
end
local obj=compileExpr(target.obj)
if target.key.k=="Const"then
local key=target.key.value
return function(r)
local o=obj(r)
o[key]=value(r)
end
end
local key=compileExpr(target.key)
return function(r)
local o,kk=obj(r),key(r)
o[kk]=value(r)
end
elseif target.k=="LocalVar"and not target.var.captured then
local slot=target.var.slot
local valueNode=exprs[1]
local leftSlot=valueNode.k=="Binary"and localSlot(valueNode.left)
local op=valueNode.op
if leftSlot and(op=="+"or op=="-"or op=="*"or op=="/"or op=="..")then
if valueNode.right.k=="Const"then
local c=valueNode.right.value
if op=="+"then return mark(function(r)r[slot]=r[leftSlot]+c end,valueNode.line)
elseif op=="-"then return mark(function(r)r[slot]=r[leftSlot]-c end,valueNode.line)
elseif op=="*"then return mark(function(r)r[slot]=r[leftSlot]*c end,valueNode.line)
elseif op=="/"then return mark(function(r)r[slot]=r[leftSlot]/c end,valueNode.line)
end
return mark(function(r)r[slot]=r[leftSlot]..c end,valueNode.line)
end
local b=compileExpr(valueNode.right)
if op=="+"then return mark(function(r)r[slot]=r[leftSlot]+b(r)end,valueNode.line)
elseif op=="-"then return mark(function(r)r[slot]=r[leftSlot]-b(r)end,valueNode.line)
elseif op=="*"then return mark(function(r)r[slot]=r[leftSlot]*b(r)end,valueNode.line)
elseif op=="/"then return mark(function(r)r[slot]=r[leftSlot]/b(r)end,valueNode.line)
end
return mark(function(r)r[slot]=r[leftSlot]..b(r)end,valueNode.line)
end
local kind,a,b=simpleIndex(valueNode)
if kind==1 then
return mark(function(r)r[slot]=r[a][r[b]]end,valueNode.line)
elseif kind==2 then
return mark(function(r)r[slot]=r[a][b]end,valueNode.line)
elseif kind==3 then
return mark(function(r)r[slot]=r[UPVALUES][a][1][r[b]]end,valueNode.line)
end
return function(r)
r[slot]=value(r)
end
elseif target.k=="Global"then
local name,ei=target.name,envIndex
return function(r)
r[UPVALUES][ei][name]=value(r)
end
end
local assign=variableAssigner(target)
return function(r)
assign(r,(value(r)))
end
end
local count= #targets
local slots={}
for i,target in targets do
local slot=localSlot(target)
if slot==nil or table.find(slots,slot)then
slots=nil
break
end
slots[i]=slot
end
if slots and#exprs==1 and isMultiValue(exprs[1])then
return mark(storeMulti(slots,compileMulti(exprs[1])),exprs[1].line)
elseif slots and#exprs==count and count<=6 and not isMultiValue(exprs[count])then
local each={}
for i,e in exprs do
each[i]=compileExpr(e)
end
return storeEach(slots,each)
end
local objs,keys,assigners={},{},{}
local anyIndex=false
for i,target in targets do
if target.k=="Index"then
anyIndex=true
objs[i]=compileExpr(target.obj)
keys[i]=compileExpr(target.key)
else
assigners[i]=variableAssigner(target)
end
end
local list=compileList(exprs)
if slots then
return function(r)
local values=list(r)
for i=1,count do
r[slots[i]]=values[i]
end
end
elseif not anyIndex then
return function(r)
local values=list(r)
for i=1,count do
assigners[i](r,values[i])
end
end
end
return function(r)
local objValues,keyValues={},{}
for i=1,count do
if objs[i]then
objValues[i]=objs[i](r)
keyValues[i]=keys[i](r)
end
end
local values=list(r)
for i=1,count do
if objs[i]then
objValues[i][keyValues[i]]=values[i]
else
assigners[i](r,values[i])
end
end
end
end
local function compileCompoundAssign(node)
local target,op=node.target,node.op
local value=compileExpr(node.value)
local arithmetic=ARITHMETIC[op]
if target.k=="Index"then
local obj,key=compileExpr(target.obj),compileExpr(target.key)
return function(r)
local o,kk=obj(r),key(r)
o[kk]=arithmetic(o[kk],value(r))
end
elseif target.k=="LocalVar"and not target.var.captured then
local slot=target.var.slot
if op=="+"then
return function(r)
r[slot]+=value(r)
end
elseif op=="-"then
return function(r)
r[slot]-=value(r)
end
elseif op==".."then
return function(r)
r[slot]..=value(r)
end
end
return function(r)
r[slot]=arithmetic(r[slot],value(r))
end
end
local get=compileExpr(target)
local set=variableAssigner(target)
return function(r)
set(r,arithmetic(get(r),value(r)))
end
end
local function compileNumericFor(node)
local start,limit=compileExpr(node.start),compileExpr(node.limit)
local step=node.step and compileExpr(node.step)
local body=compileBlock(node.body)
local slot,captured=node.var.slot,node.var.captured
local function bounds(r)
local a0,b0,c0=start(r),limit(r),1
if step then
c0=step(r)
end
local a,b,c=tonumber(a0),tonumber(b0),tonumber(c0)
if not a then
error("invalid 'for' initial value (number expected, got "..typeof(a0)..")")
elseif not b then
error("invalid 'for' limit (number expected, got "..typeof(b0)..")")
elseif not c then
error("invalid 'for' step (number expected, got "..typeof(c0)..")")
end
return a,b,c
end
if captured then
return function(r)
local a,b,c=bounds(r)
for i=a,b,c do
r[slot]={i}
local signal=body(r)
if signal and signal~=CONTINUE then
if signal==BREAK then
break
end
return signal
end
end
return nil
end
end
return function(r)
local a,b,c=bounds(r)
for i=a,b,c do
r[slot]=i
local signal=body(r)
if signal and signal~=CONTINUE then
if signal==BREAK then
break
end
return signal
end
end
return nil
end
end
local function compileGenericFor(node)
local exprs,vars=node.exprs,node.vars
local body=compileBlock(node.body)
local first3
if#exprs==1 then
first3=compileMulti(exprs[1])
else
local list=compileList(exprs)
first3=function(r)
local values=list(r)
return values[1],values[2],values[3]
end
end
local count= #vars
local anyCaptured=false
for _,var in vars do
anyCaptured=anyCaptured or var.captured
end
if count<=2 and not anyCaptured then
local slot1=vars[1].slot
local slot2=vars[2]and vars[2].slot or slot1
return function(r)
for a,b in getIterator(first3(r))do
r[slot2]=b
r[slot1]=a
local signal=body(r)
if signal and signal~=CONTINUE then
if signal==BREAK then
break
end
return signal
end
end
return nil
end
end
local declarers={}
for i,var in vars do
declarers[i]=localDeclarer(var)
end
return function(r)
local f,s,control=getIterator(first3(r))
while true do
CALLEE=f
local values=pack(f(s,control))
local firstValue=values[1]
if firstValue==nil then
break
end
control=firstValue
for i=1,count do
declarers[i](r,values[i])
end
local signal=body(r)
if signal and signal~=CONTINUE then
if signal==BREAK then
break
end
return signal
end
end
return nil
end
end
local function compileReturn(node)
local exprs=node.exprs
if#exprs==0 then
return function(r)
r[RESULT]=NO_VALUES
return RETURN_MANY
end
elseif#exprs==1 and not isMultiValue(exprs[1])then
local e=compileExpr(exprs[1])
return function(r)
r[RESULT]=e(r)
return RETURN_ONE
end
elseif#exprs==1 then
local e=compileMulti(exprs[1])
return function(r)
r[RESULT]=pack(e(r))
return RETURN_MANY
end
end
local list=compileList(exprs)
return function(r)
local values,count=list(r)
values.n=count
r[RESULT]=values
return RETURN_MANY
end
end
local function compileIf(condNode,thenFn,elseFn)
local s=localSlot(condNode)
if s then
if elseFn then
return function(r)if r[s]then return thenFn(r)end return elseFn(r)end
end
return function(r)if r[s]then return thenFn(r)end return end
end
s=condNode.k=="Binary"and condNode.right.k=="Const"and localSlot(condNode.left)
if s then
local op,c=condNode.op,condNode.right.value
local fn
if elseFn then
if op=="<="then fn=function(r)if r[s]<=c then return thenFn(r)end return elseFn(r)end
elseif op=="<"then fn=function(r)if r[s]<c then return thenFn(r)end return elseFn(r)end
elseif op==">="then fn=function(r)if r[s]>=c then return thenFn(r)end return elseFn(r)end
elseif op==">"then fn=function(r)if r[s]>c then return thenFn(r)end return elseFn(r)end
elseif op=="=="then fn=function(r)if r[s]==c then return thenFn(r)end return elseFn(r)end
elseif op=="~="then fn=function(r)if r[s]~=c then return thenFn(r)end return elseFn(r)end
end
else
if op=="<="then fn=function(r)if r[s]<=c then return thenFn(r)end return end
elseif op=="<"then fn=function(r)if r[s]<c then return thenFn(r)end return end
elseif op==">="then fn=function(r)if r[s]>=c then return thenFn(r)end return end
elseif op==">"then fn=function(r)if r[s]>c then return thenFn(r)end return end
elseif op=="=="then fn=function(r)if r[s]==c then return thenFn(r)end return end
elseif op=="~="then fn=function(r)if r[s]~=c then return thenFn(r)end return end
end
end
if fn then
return mark(fn,condNode.line)
end
end
local cond=compileExpr(condNode)
if elseFn then
return function(r)
if cond(r)then
return thenFn(r)
end
return elseFn(r)
end
end
return function(r)
if cond(r)then
return thenFn(r)
end
return
end
end
local DECISION_OPS={["<="]=1,["<"]=2,[">="]=3,[">"]=4,["=="]=5,["~="]=6}
local DECISION_MEMORY=512
local function decisionSlot(ifNode)
local first=ifNode.conds[1]
return first.k=="Binary"and DECISION_OPS[first.op]and first.right.k=="Const"and localSlot(first.left)or nil
end
local function decisionNode(ifNode,s,compileBranch,counter)
local n= #ifNode.conds
for _,cond in ifNode.conds do
local op=cond.k=="Binary"and DECISION_OPS[cond.op]
if not op or cond.right.k~="Const"or localSlot(cond.left)~=s then
return nil
elseif op<=4 and type(cond.right.value)~="number"then
return nil
end
end
local function branch(nodes)
if nodes==nil then
return function()
return
end
elseif#nodes==1 and nodes[1].k=="If"then
local inner=decisionNode(nodes[1],s,compileBranch,counter)
if inner then
return inner
end
end
return compileBranch(nodes)
end
local node={n=n,ops=create(n),consts=create(n),branches=create(n),line=ifNode.line}
for i,cond in ifNode.conds do
node.ops[i]=DECISION_OPS[cond.op]
node.consts[i]=cond.right.value
node.branches[i]=branch(ifNode.blocks[i])
end
node.elseBranch=branch(ifNode.elseBlock)
counter[1]+=n
return node
end
local function decide(node,v)
while true do
local ops,consts=node.ops,node.consts
local nextNode=node.elseBranch
for i=1,node.n do
local op,c=ops[i],consts[i]
local hit
if op==1 then
hit=v<=c
elseif op==2 then
hit=v<c
elseif op==3 then
hit=v>=c
elseif op==4 then
hit=v>c
elseif op==5 then
hit=v==c
else
hit=v~=c
end
if hit then
nextNode=node.branches[i]
break
end
end
if type(nextNode)=="function"then
return nextNode
end
node=nextNode
end
end
local function compileDecision(ifNode,compileBranch)
local s=decisionSlot(ifNode)
if not s then
return nil
end
if#ifNode.conds<2 then
local function nested(nodes)
return nodes~=nil and#nodes==1 and nodes[1].k=="If"and decisionSlot(nodes[1])==s
end
if not nested(ifNode.blocks[1])and not nested(ifNode.elseBlock)then
return nil
end
end
local counter={0}
local root=decisionNode(ifNode,s,compileBranch,counter)
if not root then
return nil
end
local memory,remembered={},0
return mark(function(r)
local v=r[s]
local leaf=memory[v]
if leaf==nil then
leaf=decide(root,v)
local kind=type(v)
if(kind=="number"and v==v or kind=="string")and remembered<DECISION_MEMORY then
remembered+=1
memory[v]=leaf
end
end
return leaf(r)
end,ifNode.line)
end
local function branchReturn(nodes)
if nodes==nil or#nodes~=1 or nodes[1].k~="Return"or#nodes[1].exprs~=1 then
return nil
end
local e=nodes[1].exprs[1]
if isMultiValue(e)then
return RETURN_MANY,mark(compileMulti(e),nodes[1].line)
end
return RETURN_ONE,mark(compileExpr(e),nodes[1].line)
end
local function compileStatementRaw(node)
local k=node.k
if k=="Local"then
return compileLocal(node)
elseif k=="LocalFunction"then
local slot,captured=node.var.slot,node.var.captured
local make=compileFunction(node.func)
if captured then
return function(r)
local box={}
r[slot]=box
box[1]=make(r)
end
end
return function(r)
r[slot]=make(r)
end
elseif k=="Assign"then
return compileAssign(node)
elseif k=="CompoundAssign"then
return compileCompoundAssign(node)
elseif k=="CallStatement"then
local callNode=node.call
local args=callNode.args
if#args<=2 then
local a1,a2
if#args==1 then
a1=compileMulti(args[1])
elseif#args==2 then
a1,a2=compileExpr(args[1]),compileMulti(args[2])
end
if callNode.k=="Method"and not allSimple(args)then
local call=compileExpr(callNode)
return function(r)
call(r)
end
elseif callNode.k=="Method"then
local obj,name=compileExpr(callNode.obj),callNode.name
if#args==0 then
return mark(function(r)
local o=obj(r)
local f=o[name]
CALLEE=f
f(o)
end,callNode.line)
elseif#args==1 then
return mark(function(r)
local o=obj(r)
local f=o[name]
CALLEE=f
f(o,a1(r))
end,callNode.line)
end
return mark(function(r)
local o=obj(r)
local f=o[name]
CALLEE=f
f(o,a1(r),a2(r))
end,callNode.line)
end
local fn=compileExpr(callNode.fn)
if#args==0 then
return mark(function(r)
local f=fn(r)
CALLEE=f
f()
end,callNode.line)
elseif#args==1 then
return mark(function(r)
local f=fn(r)
CALLEE=f
f(a1(r))
end,callNode.line)
end
return mark(function(r)
local f=fn(r)
CALLEE=f
f(a1(r),a2(r))
end,callNode.line)
end
local call=compileExpr(callNode)
return function(r)
call(r)
end
elseif k=="Do"then
return compileBlock(node.body)
elseif k=="While"then
local cond,body=compileExpr(node.cond),compileBlock(node.body)
local condSlot=localSlot(node.cond)
if node.cond.k=="Const"and node.cond.value then
return function(r)
while true do
local signal=body(r)
if signal and signal~=CONTINUE then
if signal==BREAK then
break
end
return signal
end
end
return nil
end
elseif condSlot then
return function(r)
while r[condSlot]do
local signal=body(r)
if signal and signal~=CONTINUE then
if signal==BREAK then
break
end
return signal
end
end
return nil
end
end
return function(r)
while cond(r)do
local signal=body(r)
if signal and signal~=CONTINUE then
if signal==BREAK then
break
end
return signal
end
end
return nil
end
elseif k=="Repeat"then
local body,cond=compileBlock(node.body),compileExpr(node.cond)
return function(r)
repeat
local signal=body(r)
if signal and signal~=CONTINUE then
if signal==BREAK then
break
end
return signal
end
until cond(r)
return nil
end
elseif k=="If"then
local simple= #node.conds==1 and(branchReturn(node.blocks[1])or branchReturn(node.elseBlock))
if not simple then
local decision=compileDecision(node,compileBlock)
if decision then
return decision
end
end
local conds,blocks={},{}
for i,cond in node.conds do
conds[i]=compileExpr(cond)
blocks[i]=compileBlock(node.blocks[i])
end
local elseBlock=node.elseBlock and compileBlock(node.elseBlock)
if#conds==1 then
local cond,thenBlock=conds[1],blocks[1]
local thenKind,thenValue=branchReturn(node.blocks[1])
local elseKind,elseValue=branchReturn(node.elseBlock)
if thenKind or elseKind then
return function(r)
if cond(r)then
if thenKind==RETURN_ONE then
r[RESULT]=thenValue(r)
return RETURN_ONE
elseif thenKind==RETURN_MANY then
r[RESULT]=pack(thenValue(r))
return RETURN_MANY
end
return thenBlock(r)
end
if elseKind==RETURN_ONE then
r[RESULT]=elseValue(r)
return RETURN_ONE
elseif elseKind==RETURN_MANY then
r[RESULT]=pack(elseValue(r))
return RETURN_MANY
elseif elseBlock then
return elseBlock(r)
end
return nil
end
end
return compileIf(node.conds[1],thenBlock,elseBlock)
end
local n= #conds
return function(r)
for i=1,n do
if conds[i](r)then
return blocks[i](r)
end
end
if elseBlock then
return elseBlock(r)
end
return nil
end
elseif k=="NumericFor"then
return compileNumericFor(node)
elseif k=="GenericFor"then
return compileGenericFor(node)
elseif k=="Return"then
return compileReturn(node)
elseif k=="Break"then
return function()
return BREAK
end
elseif k=="Continue"then
return function()
return CONTINUE
end
end
error("unknown statement "..tostring(k))
end
local function compileStatement(node)
return mark(compileStatementRaw(node),node.line)
end
compileBlock=function(nodes)
local count= #nodes
local last=nodes[count]
if count>=2 and last.k=="Return"and#last.exprs==1 then
local list={}
for i=1,count-1 do
list[i]=compileStatement(nodes[i])
end
local tailNode=last.exprs[1]
local many=isMultiValue(tailNode)
local tail=if many then compileMulti(tailNode)else compileExpr(tailNode)
local n=count-1
if n==1 then
local first=list[1]
if many then
return mark(function(r)
local signal=first(r)
if signal then
return signal
end
r[RESULT]=pack(tail(r))
return RETURN_MANY
end,last.line)
end
return mark(function(r)
local signal=first(r)
if signal then
return signal
end
r[RESULT]=tail(r)
return RETURN_ONE
end,last.line)
end
if many then
return mark(function(r)
for i=1,n do
local signal=list[i](r)
if signal then
return signal
end
end
r[RESULT]=pack(tail(r))
return RETURN_MANY
end,last.line)
end
return mark(function(r)
for i=1,n do
local signal=list[i](r)
if signal then
return signal
end
end
r[RESULT]=tail(r)
return RETURN_ONE
end,last.line)
end
local list={}
for i,node in nodes do
list[i]=compileStatement(node)
end
local n= #list
if n==0 then
return function()
return nil
end
elseif n==1 then
return list[1]
elseif n==2 then
local first,second=list[1],list[2]
return function(r)
local signal=first(r)
if signal then
return signal
end
return second(r)
end
end
return function(r)
for i=1,n do
local signal=list[i](r)
if signal then
return signal
end
end
return nil
end
end
local function compileReturnValues(node)
local exprs=node.exprs
local n= #exprs
if n>6 then
local list=compileList(exprs)
return function(r)
local values,count=list(r)
return unpack(values,1,count)
end
end
local items={}
for i,e in exprs do
items[i]=if i==n then compileMulti(e)else compileExpr(e)
end
local e1,e2,e3,e4,e5,e6=unpack(items,1,6)
if n==0 then
return function()
return
end
elseif n==1 then
return e1
elseif n==2 then
return function(r)
return e1(r),e2(r)
end
elseif n==3 then
return function(r)
return e1(r),e2(r),e3(r)
end
elseif n==4 then
return function(r)
return e1(r),e2(r),e3(r),e4(r)
end
elseif n==5 then
return function(r)
return e1(r),e2(r),e3(r),e4(r),e5(r)
end
elseif n==6 then
return function(r)
return e1(r),e2(r),e3(r),e4(r),e5(r),e6(r)
end
end
return nil
end
local compileTail
compileTail=function(nodes)
local count= #nodes
local last=nodes[count]
local final
if last and last.k=="Return"then
final=mark(compileReturnValues(last),last.line)
elseif last and last.k=="If"then
final=compileDecision(last,compileTail)
end
if final then
elseif last and last.k=="If"then
local elseTail=last.elseBlock and compileTail(last.elseBlock)
if#last.conds==1 then
final=compileIf(last.conds[1],compileTail(last.blocks[1]),elseTail)
else
local conds,tails={},{}
for i,cond in last.conds do
conds[i]=compileExpr(cond)
tails[i]=compileTail(last.blocks[i])
end
local n= #conds
final=function(r)
for i=1,n do
if conds[i](r)then
return tails[i](r)
end
end
if elseTail then
return elseTail(r)
end
return
end
end
elseif last and last.k=="Do"then
final=compileTail(last.body)
end
local n=if final then count-1 else count
if n==0 then
return final or function()
return
end
end
local list={}
for i=1,n do
list[i]=compileStatement(nodes[i])
end
if n==1 and final then
local first=list[1]
return function(r)
local signal=first(r)
if signal==RETURN_ONE then
return r[RESULT]
elseif signal==RETURN_MANY then
local values=r[RESULT]
return unpack(values,1,values.n)
end
return final(r)
end
end
return function(r)
for i=1,n do
local signal=list[i](r)
if signal==RETURN_ONE then
return r[RESULT]
elseif signal==RETURN_MANY then
local values=r[RESULT]
return unpack(values,1,values.n)
end
end
if final then
return final(r)
end
return
end
end
compileFunction=function(proto)
local upvalueCount= #proto.upvals
local parentEnvIndex=envIndex
local myEnvIndex=upvalueCount+1
envIndex=myEnvIndex
local statements,statementCount,tail={},#proto.body,nil
local tailCond,thenValue,elseValue
local last=proto.body[statementCount]
if last and last.k=="Return"and#last.exprs==1 then
statementCount-=1
tail=mark(compileMulti(last.exprs[1]),last.line)
elseif last and last.k=="If"and#last.conds==1 and branchReturn(last.blocks[1])and branchReturn(last.elseBlock)then
statementCount-=1
tailCond=compileExpr(last.conds[1])
thenValue=select(2,branchReturn(last.blocks[1]))
elseValue=select(2,branchReturn(last.elseBlock))
elseif last and(last.k=="Return"or last.k=="If"or last.k=="Do")then
statementCount-=1
tail=compileTail({last})
end
for i=1,statementCount do
statements[i]=compileStatement(proto.body[i])
end
envIndex=parentEnvIndex
local paramCount= #proto.params
local isVararg=proto.isVararg
local shortName=if proto.name==nil or proto.name=="main chunk"then""else match(proto.name,"[^.:]*$")
local definedLine=if proto.line and proto.line>0 then proto.line else 1
local capturedParams={}
for _,var in proto.params do
if var.captured then
capturedParams[ #capturedParams+1]=var.slot
end
end
local capturedCount= #capturedParams
local fromParentLocal,sourceIndex={},{}
for i,desc in proto.upvals do
fromParentLocal[i]=desc.fromParentLocal
sourceIndex[i]=desc.index
end
return function(parent)
local upvalues=create(myEnvIndex)
for i=1,upvalueCount do
if fromParentLocal[i]then
upvalues[i]=parent[sourceIndex[i]]
else
upvalues[i]=parent[UPVALUES][sourceIndex[i]]
end
end
upvalues[myEnvIndex]=parent[UPVALUES][parentEnvIndex]
local function run(...)
local varargs=if isVararg then pack(select(paramCount+1,...))else false
local r={upvalues,varargs,false,...}
for i=1,capturedCount do
local slot=capturedParams[i]
r[slot]={r[slot]}
end
for i=1,statementCount do
local signal=statements[i](r)
if signal==RETURN_ONE then
return r[RESULT]
elseif signal==RETURN_MANY then
local values=r[RESULT]
return unpack(values,1,values.n)
end
end
if tail then
return tail(r)
elseif tailCond then
if tailCond(r)then
return thenValue(r)
end
return elseValue(r)
end
return
end
local function entry(...)
if CALLEE==entry or SITES[info(2,"f")]~=nil then
CALLEE=nil
local varargs=if isVararg then pack(select(paramCount+1,...))else false
local r={upvalues,varargs,false,...}
for i=1,capturedCount do
local slot=capturedParams[i]
r[slot]={r[slot]}
end
for i=1,statementCount do
local signal=statements[i](r)
if signal==RETURN_ONE then
return r[RESULT]
elseif signal==RETURN_MANY then
local values=r[RESULT]
return unpack(values,1,values.n)
end
end
if tail then
return tail(r)
elseif tailCond then
if tailCond(r)then
return thenValue(r)
end
return elseValue(r)
end
return
end
if(...)==INFO_SENTINEL then
return shortName,definedLine,paramCount,isVararg,chunkName
end
if(...)==ENV_SENTINEL then
local _,newEnv= ...
if newEnv~=nil then
upvalues[myEnvIndex]=adoptEnvironment(newEnv)
end
return upvalues[myEnvIndex]
end
return protect(run,...)
end
if ENTRY_LINE==nil then
ENTRY_LINE,RUN_LINE=info(entry,"l"),info(run,"l")
end
return entry
end
end
return compileFunction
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
local BYTECODE_SIGNATURE="\27LSB"
local BYTECODE_VERSION=3
local NODE_KINDS={
{"Const","value:const"},
{"LocalVar","var:var"},
{"Upvalue","index:uint"},
{"Global","name:string"},
{"Index","line:line obj:node key:node"},
{"Call","line:line fn:node args:nodes"},
{"Method","line:line obj:node name:string args:nodes"},
{"Vararg",""},
{"Function","params:vars isVararg:bool body:nodes upvals:upvals name:string? source:string?"},
{"Paren","inner:node"},
{"Binary","line:line op:string left:node right:node"},
{"Unary","line:line op:string operand:node"},
{"Table","items:items"},
{"IfExpr","conds:nodes values:nodes elseValue:node"},
{"Interpolated","strings:strings exprs:nodes"},
{"Local","line:line vars:vars exprs:nodes"},
{"LocalFunction","line:line var:var func:node"},
{"Assign","line:line targets:nodes exprs:nodes"},
{"CompoundAssign","line:line target:node op:string value:node"},
{"CallStatement","line:line call:node"},
{"Do","line:line body:nodes"},
{"While","line:line cond:node body:nodes"},
{"Repeat","line:line body:nodes cond:node"},
{"If","line:line conds:nodes blocks:blocks elseBlock:nodes?"},
{"NumericFor","line:line var:var start:node limit:node step:node? body:nodes"},
{"GenericFor","line:line vars:vars exprs:nodes body:nodes"},
{"Return","line:line exprs:nodes"},
{"Break","line:line"},
{"Continue","line:line"},
}
local KIND_NUMBER,KIND_INFO={},{}
local LOOP_KINDS={While=true,Repeat=true,NumericFor=true,GenericFor=true}
local OPERATORS={Binary=BINARY_PRIORITY,Unary={["not"]=true,["-"]=true,["#"]=true},CompoundAssign={}}
for _,op in COMPOUND_OPS do
OPERATORS.CompoundAssign[op]=true
end
for number,entry in NODE_KINDS do
local fields={}
for name,fieldType in string.gmatch(entry[2],"(%w+):([%w?]+)")do
fields[ #fields+1]={name=name,type=fieldType}
end
KIND_NUMBER[entry[1]]=number
KIND_INFO[number]={kind=entry[1],fields=fields}
end
local function encode(proto)
local out,n={},0
local strings,stringIndex={},{}
local function emit(s)
n+=1
out[n]=s
end
local function uint(value)
while value>=128 do
emit(char(value%128+128))
value=value//128
end
emit(char(value))
end
local function str(s)
if s==nil then
uint(0)
return
end
local index=stringIndex[s]
if not index then
index= #strings+1
strings[index]=s
stringIndex[s]=index
end
uint(index)
end
local function const(value)
local t=type(value)
if value==nil then
uint(0)
elseif value==false then
uint(1)
elseif value==true then
uint(2)
elseif t=="number"then
if value==floor(value)and value>=0 and value<2^53 and 1/value>0 then
uint(3)
uint(value)
elseif value==floor(value)and value<0 and value> -2^53 then
uint(4)
uint(-value)
else
uint(5)
emit(string.pack("<d",value))
end
elseif t=="string"then
uint(6)
str(value)
else
error("cannot save a constant of type "..t)
end
end
local writeNode
local function writeNodes(list)
uint(#list)
for _,node in list do
writeNode(node)
end
end
local function writeVar(var)
uint(var.slot*2+(if var.captured then 1 else 0))
end
local function writeField(fieldType,value)
if fieldType=="node"then
writeNode(value)
elseif fieldType=="node?"then
if value==nil then
uint(0)
else
writeNode(value)
end
elseif fieldType=="nodes"then
writeNodes(value)
elseif fieldType=="nodes?"then
if value==nil then
uint(0)
else
uint(1)
writeNodes(value)
end
elseif fieldType=="blocks"then
uint(#value)
for _,list in value do
writeNodes(list)
end
elseif fieldType=="var"then
writeVar(value)
elseif fieldType=="vars"then
uint(#value)
for _,var in value do
writeVar(var)
end
elseif fieldType=="uint"then
uint(value)
elseif fieldType=="line"then
uint(value or 0)
elseif fieldType=="bool"then
uint(if value then 1 else 0)
elseif fieldType=="string"or fieldType=="string?"then
str(value)
elseif fieldType=="strings"then
uint(#value)
for _,s in value do
str(s)
end
elseif fieldType=="const"then
const(value)
elseif fieldType=="upvals"then
uint(#value)
for _,desc in value do
uint(desc.index*2+(if desc.fromParentLocal then 1 else 0))
end
elseif fieldType=="items"then
uint(#value)
for _,item in value do
if item.key then
uint(1)
writeNode(item.key)
else
uint(0)
end
writeNode(item.value)
end
else
error("unknown field type "..fieldType)
end
end
writeNode=function(node)
local number=KIND_NUMBER[node.k]
uint(number)
for _,field in KIND_INFO[number].fields do
writeField(field.type,node[field.name])
end
end
writeNode(proto)
local body=concat(out,"",1,n)
out,n={},0
emit(BYTECODE_SIGNATURE)
uint(BYTECODE_VERSION)
uint(#strings)
for _,s in strings do
uint(#s)
emit(s)
end
emit(body)
return concat(out,"",1,n)
end
local function decode(data:string)
local pos= #BYTECODE_SIGNATURE+1
local size= #data
local function fail(message)
error("invalid bytecode: "..message,0)
end
if sub(data,1,#BYTECODE_SIGNATURE)~=BYTECODE_SIGNATURE then
fail("missing signature")
end
local function uint()
local value,scale=0,1
while true do
local b=byte(data,pos)
if not b then
fail("unexpected end of data")
end
pos+=1
if b<128 then
return value+b*scale
end
value+=(b-128)*scale
scale*=128
if scale>2^56 then
fail("number too large")
end
end
end
local version=uint()
if version~=BYTECODE_VERSION then
fail("unsupported version "..version.." (expected "..BYTECODE_VERSION..")")
end
local strings={}
for i=1,uint()do
local length=uint()
if pos+length-1>size then
fail("string runs past the end")
end
strings[i]=sub(data,pos,pos+length-1)
pos+=length
end
local function str()
local index=uint()
if index==0 then
return nil
end
local s=strings[index]
if s==nil then
fail("bad string index")
end
return s
end
local function const()
local tag=uint()
if tag==0 then
return nil
elseif tag==1 then
return false
elseif tag==2 then
return true
elseif tag==3 then
return uint()
elseif tag==4 then
return-uint()
elseif tag==5 then
if pos+7>size then
fail("unexpected end of data")
end
local value=string.unpack("<d",data,pos)
pos+=8
return value
elseif tag==6 then
local s=str()
if s==nil then
fail("bad string constant")
end
return s
end
fail("bad constant tag "..tag)
end
local function var()
local value=uint()
local slot=value//2
if slot<=FIRST_SLOT_OFFSET then
fail("bad variable slot")
end
return{slot=slot,captured=value%2==1}
end
local readNode
local function readNodes()
local list={}
for i=1,uint()do
list[i]=readNode(true)
end
return list
end
local function readField(fieldType)
if fieldType=="node"then
return readNode(true)
elseif fieldType=="node?"then
return readNode(false)
elseif fieldType=="nodes"then
return readNodes()
elseif fieldType=="nodes?"then
if uint()==0 then
return nil
end
return readNodes()
elseif fieldType=="blocks"then
local blocks={}
for i=1,uint()do
blocks[i]=readNodes()
end
return blocks
elseif fieldType=="var"then
return var()
elseif fieldType=="vars"then
local vars={}
for i=1,uint()do
vars[i]=var()
end
return vars
elseif fieldType=="uint"then
local value=uint()
if value==0 then
fail("bad index")
end
return value
elseif fieldType=="line"then
local value=uint()
return if value==0 then nil else value
elseif fieldType=="bool"then
return uint()==1
elseif fieldType=="string"then
local s=str()
if s==nil then
fail("missing string")
end
return s
elseif fieldType=="string?"then
return str()
elseif fieldType=="strings"then
local list={}
for i=1,uint()do
local s=str()
if s==nil then
fail("missing string")
end
list[i]=s
end
return list
elseif fieldType=="const"then
return const()
elseif fieldType=="upvals"then
local upvals={}
for i=1,uint()do
local value=uint()
local desc={index=value//2,fromParentLocal=value%2==1}
if desc.index==0 or(desc.fromParentLocal and desc.index<=FIRST_SLOT_OFFSET)then
fail("bad upvalue")
end
upvals[i]=desc
end
return upvals
elseif fieldType=="items"then
local items={}
for i=1,uint()do
local key=nil
if uint()==1 then
key=readNode(true)
end
items[i]={key=key,value=readNode(true)}
end
return items
end
fail("unknown field type "..fieldType)
end
local inLoop=false
readNode=function(required)
local number=uint()
if number==0 then
if required then
fail("missing node")
end
return nil
end
local info=KIND_INFO[number]
if not info then
fail("unknown node kind "..number)
end
local node={k=info.kind}
local kind=info.kind
if(kind=="Break"or kind=="Continue")and not inLoop then
fail(string.lower(kind).." outside a loop")
end
local outerInLoop=inLoop
if LOOP_KINDS[kind]then
inLoop=true
elseif kind=="Function"then
inLoop=false
end
for _,field in info.fields do
node[field.name]=readField(field.type)
end
inLoop=outerInLoop
local known=OPERATORS[node.k]
if known and not known[node.op]then
fail("unknown operator "..tostring(node.op))
end
return node
end
local proto=readNode(true)
if proto.k~="Function"then
fail("the main node must be a function")
end
if pos~=size+1 then
fail("extra data after the end")
end
return proto
end
local function isBytecode(value)
return type(value)=="string"and sub(value,1,#BYTECODE_SIGNATURE)==BYTECODE_SIGNATURE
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
function Lumen.compile(source:string,chunkName:string?)
if type(source)~="string"then
return nil,"source must be a string, got "..type(source)
end
local ok,result=pcall(parse,source,chunkId(chunkName or source))
if ok then
return result
end
return nil,tostring(result)
end
function Lumen.toBytecode(sourceOrProto,chunkName:string?)
local proto,err=sourceOrProto,nil
if type(sourceOrProto)=="string"then
proto,err=Lumen.compile(sourceOrProto,chunkName)
if not proto then
return nil,err
end
end
local ok,result=pcall(encode,proto)
if ok then
return result
end
return nil,tostring(result)
end
function Lumen.toLuauBytecode(source:string,chunkName:string?)
if type(source)~="string"then
return nil,"source must be a string, got "..type(source)
end
local chunk=chunkId(chunkName or source)
local ok,result=pcall(parse,source,chunk)
if not ok then
return nil,tostring(result)
end
local compiled,bytecode=pcall(compileLuau,result,chunk)
if not compiled then
return nil,tostring(bytecode)
end
return bytecode
end
function Lumen.fromBytecode(bytecode:string)
if not isBytecode(bytecode)then
return nil,"invalid bytecode: missing signature"
end
local ok,result=pcall(decode,bytecode)
if ok then
return result
end
return nil,tostring(result)
end
function Lumen.load(protoOrBytecode,env:{[any]:any}?)
local proto=protoOrBytecode
if type(protoOrBytecode)=="string"then
local err
proto,err=Lumen.fromBytecode(protoOrBytecode)
if not proto then
return nil,err
end
end
local ok,result=pcall(function()
local compileFunction=newCompiler(proto.source or"Lumen")
local make=compileFunction(proto)
return make({{adoptEnvironment(env or newDefaultEnvironment())}})
end)
if ok then
return result
end
local message=tostring(result)
local prefix=MODULE_SOURCE..":"
if sub(message,1,#prefix)==prefix then
message=gsub(sub(message,#prefix+1),"^%d+: ","")
end
return nil,message
end
function Lumen.loadstring(source:string,env:{[any]:any}?,chunkName:string?)
if isBytecode(source)then
return Lumen.load(source,env)
end
local proto,err=Lumen.compile(source,chunkName)
if not proto then
return nil,err
end
return Lumen.load(proto,env)
end
function Lumen.getfenv(fn)
if not isScriptFunction(fn)then
error("bad argument #1 to 'getfenv' (function from a Lumen script expected)",2)
end
return fn(ENV_SENTINEL)
end
function Lumen.setfenv(fn,env)
if not isScriptFunction(fn)then
error("bad argument #1 to 'setfenv' (function from a Lumen script expected)",2)
elseif type(env)~="table"then
error("bad argument #2 to 'setfenv' (table expected, got "..type(env)..")",2)
end
fn(ENV_SENTINEL,env)
return fn
end
function Lumen.run(source:string,env:{[any]:any}?,...)
local fn,err=Lumen.loadstring(source,env)
if not fn then
error(err,2)
end
return fn(...)
end
return setmetatable(Lumen,{
__call=function(_,source,env,chunkName)
return Lumen.loadstring(source,env,chunkName)
end,
})
