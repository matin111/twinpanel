"use client";

import {FormEvent,useEffect,useMemo,useState} from "react";
import Link from "next/link";
import {PortalShell} from "./portal-shells";
import {Card,PageHead,Badge} from "./ui";
import {useCustomerSession} from "../lib/customer-session";
import {customerApi,PaymentIntent,StoreOrder} from "../lib/customer-api";
import {useI18n} from "../lib/i18n";
import {paymentDateTehran} from "../lib/payment-date-tehran";

type Method={
  id:string;title?:string;card_number?:string;card_holder?:string;card_sheba?:string|null;address?:string;
  rate_toman?:number;asset?:string;network?:string;rate_provider?:string|null;rate_updated_at?:string|null;
  crypto_discount_percent?:number;
};
type Intent=PaymentIntent&{
  base_amount_toman?:number;payable_amount_toman?:number;has_receipt?:boolean;receipt_submitted_at?:string|null;
  crypto_amount_usdt?:string|null;crypto_asset?:string|null;crypto_amount?:string|null;crypto_rate_toman?:number|null;
  crypto_discount_percent?:number;configured_crypto_discount_percent?:number;
  original_amount_toman?:number;discount_amount_toman?:number;discounted_amount_toman?:number;
};

const MAX_RECEIPT_BYTES=12*1024*1024;
const RECEIPT_TYPES=new Set(["image/jpeg","image/png","image/webp","image/gif","application/pdf"]);
const money=(value:unknown)=>`${Number(value||0).toLocaleString("fa-IR")} تومان`;
const statusFa=(status:string)=>({pending_payment:"در انتظار پرداخت",payment_submitted:"پرداخت ثبت شده",awaiting_review:"در انتظار تأیید",approved:"تأیید شده",auto_verified:"تأیید خودکار",rejected:"رد شده",paid:"پرداخت شده",provisioning:"در حال فعال‌سازی",provision_failed:"خطای فعال‌سازی",fulfilled:"فعال شده"} as Record<string,string>)[status]||status||"—";

async function api<T>(path:string,init:RequestInit={},token?:string|null):Promise<T>{
  const headers=new Headers(init.headers);
  if(init.body&&!headers.has("Content-Type")&&!(init.body instanceof FormData))headers.set("Content-Type","application/json");
  if(token)headers.set("Authorization",`Bearer ${token}`);
  const response=await fetch(path,{...init,headers,cache:"no-store"});
  if(!response.ok){let message=`API error ${response.status}`;try{const p=await response.json() as {detail?:string;message?:string};message=p.detail||p.message||message;}catch{}throw new Error(message);}
  return response.status===204?undefined as T:response.json() as Promise<T>;
}

function CustomerPaymentsBody(){
  const {pick}=useI18n();
  const {token}=useCustomerSession();
  const [orders,setOrders]=useState<StoreOrder[]>([]);
  const [intents,setIntents]=useState<Intent[]>([]);
  const [methods,setMethods]=useState<Method[]>([]);
  const [orderId,setOrderId]=useState<number|null>(null);
  const [method,setMethod]=useState("");
  const [intent,setIntent]=useState<Intent|null>(null);
  const [loading,setLoading]=useState(true);
  const [busy,setBusy]=useState(false);
  const [error,setError]=useState("");
  const [message,setMessage]=useState("");
  const [txid,setTxid]=useState("");
  const [last4,setLast4]=useState("");
  const [polTransfer,setPolTransfer]=useState(false);
  const [tracking,setTracking]=useState("");
  const [transferDate,setTransferDate]=useState("");
  const [transferTime,setTransferTime]=useState("");
  const [copied,setCopied]=useState("");
  const [receiptFile,setReceiptFile]=useState<File|null>(null);
  const [receiptKey,setReceiptKey]=useState(0);

  const load=async()=>{
    if(!token)return;
    setLoading(true);setError("");
    try{
      const [o,p,m]=await Promise.all([customerApi.orders(token),customerApi.payments(token),customerApi.paymentMethods()]);
      const orderRows=Array.isArray(o)?o:[];
      const intentRows=Array.isArray(p)?p as Intent[]:[];
      const methodRows=Array.isArray(m?.methods)?m.methods as Method[]:[];
      setOrders(orderRows);setIntents(intentRows);setMethods(methodRows);
      const query=typeof window!=="undefined"?Number(new URLSearchParams(window.location.search).get("order")||0):0;
      const pending=orderRows.find(x=>x.id===query)||orderRows.find(x=>["pending_payment","payment_submitted","awaiting_review","provisioning","provision_failed"].includes(x.status))||null;
      setOrderId(pending?.id||null);
      const existing=intentRows.find(x=>x.order_id===pending?.id&&["pending_payment","payment_submitted","awaiting_review"].includes(x.status));
      if(existing){setIntent(existing);setMethod(existing.method||existing.payment_method||"");}
      else{
        setIntent(null);
        if(methodRows.length)setMethod(current=>current&&methodRows.some(row=>row.id===current)?current:String(methodRows[0].id||""));
        else setMethod("");
      }
    }catch(e){setError(e instanceof Error?e.message:String(e));}
    finally{setLoading(false);}
  };
  useEffect(()=>{void load();},[token]);

  const order=useMemo(()=>orders.find(x=>x.id===orderId)||null,[orders,orderId]);
  const freeOrder=Boolean(order&&Number(order.amount_toman||0)<=0);
  const currentMethod=useMemo(()=>methods.find(x=>x.id===(intent?.method||method))||null,[methods,intent,method]);
  const usingPol=Boolean(currentMethod?.card_sheba&&polTransfer);
  const isCrypto=Boolean(intent&&intent.method!=="card_to_card");
  const cryptoAsset=String(intent?.crypto_asset||currentMethod?.asset||(String(intent?.method||"").startsWith("usdt_")?"USDT":"")).toUpperCase();
  const cryptoAmount=String(intent?.crypto_amount||intent?.crypto_amount_usdt||"");
  const cryptoDiscount=Number(intent?.crypto_discount_percent||0);
  const cryptoOriginal=Number(intent?.original_amount_toman||order?.amount_toman||0);
  const cryptoDiscountAmount=Number(intent?.discount_amount_toman||0);
  const cryptoDiscounted=Number(intent?.discounted_amount_toman||intent?.base_amount_toman||0);

  const createIntent=async()=>{
    if(!token||!orderId)return;
    if(!method){setError(pick("هیچ روش پرداخت فعالی تنظیم نشده است. ابتدا روش پرداخت را از پنل مدیریت فعال کنید.","No payment method is enabled. Enable a payment method in the admin panel first."));return;}
    setBusy(true);setError("");setMessage("");
    try{const row=await api<Intent>("/v1/payments/intents",{method:"POST",body:JSON.stringify({order_id:orderId,method})},token);setIntent(row);setMethod(row.method||method);setReceiptFile(null);setReceiptKey(v=>v+1);setTxid("");}
    catch(e){setError(e instanceof Error?e.message:String(e));}
    finally{setBusy(false);}
  };

  const activateFree=async()=>{
    if(!token||!order)return;
    setBusy(true);setError("");setMessage("");
    try{
      const row=await api<StoreOrder>(`/v1/store/orders/${order.id}/activate-free`,{method:"POST"},token);
      setOrders(current=>current.map(item=>item.id===row.id?{...item,...row}:item));
      if(row.status==="fulfilled"){
        setMessage(pick("اشتراک رایگان فعال شد. در حال انتقال به اشتراک من...","Free subscription activated. Opening your subscription..."));
        window.setTimeout(()=>{window.location.href="/panel/subscription";},450);
      }else{
        setMessage(pick("فعال‌سازی در حال انجام است؛ وضعیت دوباره بررسی می‌شود.","Activation is in progress; status will be checked again."));
        window.setTimeout(()=>{void load();},1200);
      }
    }catch(e){setError(e instanceof Error?e.message:String(e));}
    finally{setBusy(false);}
  };

  const selectReceipt=(file:File|null)=>{
    setError("");
    if(!file){setReceiptFile(null);return;}
    if(file.size>MAX_RECEIPT_BYTES){setReceiptFile(null);setReceiptKey(v=>v+1);setError(pick("حجم رسید نباید بیشتر از ۱۲ مگابایت باشد.","Receipt must be 12 MB or smaller."));return;}
    if(!RECEIPT_TYPES.has(file.type)){setReceiptFile(null);setReceiptKey(v=>v+1);setError(pick("فرمت رسید باید JPG، PNG، WEBP، GIF یا PDF باشد.","Receipt must be JPG, PNG, WEBP, GIF or PDF."));return;}
    setReceiptFile(file);
  };

  const uploadReceipt=async(current:Intent)=>{
    if(!token||!receiptFile)return current;
    const form=new FormData();
    form.append("receipt",receiptFile,receiptFile.name);
    const uploaded=await api<Intent>(`/v1/payments/intents/${current.id}/receipt-upload`,{method:"POST",body:form},token);
    setIntent(uploaded);
    setReceiptFile(null);
    setReceiptKey(v=>v+1);
    return uploaded;
  };

  const submit=async(event:FormEvent)=>{
    event.preventDefault();if(!token||!intent)return;
    setBusy(true);setError("");setMessage("");
    try{
      let workingIntent=intent;
      if(!isCrypto){
        if(!workingIntent.has_receipt&&!receiptFile)throw new Error(pick("برای کارت‌به‌کارت تصویر رسید را انتخاب کنید.","Please select a receipt image for card payment."));
        if(receiptFile)workingIntent=await uploadReceipt(workingIntent);
      }
      const payload=isCrypto?{txid:txid.trim()}:{tracking_code:tracking.trim()||null,sender_card_last4:usingPol?null:last4.trim(),pol_transfer:usingPol,transfer_date:transferDate.trim(),transfer_time:transferTime.trim()};
      const row=await api<Intent>(`/v1/payments/intents/${workingIntent.id}/submit`,{method:"POST",body:JSON.stringify(payload)},token);
      setIntent(row);setMessage(isCrypto?pick("TXID ثبت شد و تأیید خودکار شبکه در حال بررسی است.","TXID submitted; automatic blockchain verification is checking it."):pick("اطلاعات و رسید پرداخت ثبت شد.","Payment details and receipt submitted."));
      void load();
    }catch(e){setError(e instanceof Error?e.message:String(e));}
    finally{setBusy(false);}
  };

  const copy=async(label:string,value:string)=>{try{await navigator.clipboard.writeText(value);setCopied(label);window.setTimeout(()=>setCopied(""),1200);}catch{}};

  if(loading)return <div className="page customer-runtime"><div className="customer-loading"><span className="customer-loader"/>{pick("در حال دریافت پرداخت‌ها...","Loading payments...")}</div></div>;

  return <div className="page customer-runtime customerPaymentsParity">
    <PageHead title={pick("پرداخت‌ها","Payments")}/>
    {error&&<div className="runtime-error">{error}</div>}{message&&<div className="runtime-success">{message}</div>}

    {order&&order.status!=="fulfilled"&&<Card className="paymentCheckoutCard">
      <div className="card-head"><div><b>{freeOrder?pick("فعال‌سازی سفارش رایگان","Free order activation"):pick("پرداخت سفارش","Order payment")} #{order.id}</b><small>{money(order.amount_toman)}</small></div><Badge tone={order.status==="provision_failed"?"bad":"warn"}>{statusFa(order.status)}</Badge></div>
      {freeOrder?<>
        <div className="runtime-success"><b>{pick("این سفارش رایگان است و نیازی به انتخاب روش پرداخت یا ثبت رسید ندارد.","This order is free; no payment method or receipt is required.")}</b></div>
        <button className="primary paymentMainAction" disabled={busy||order.status==="provisioning"} onClick={()=>void activateFree()}>{busy||order.status==="provisioning"?pick("در حال فعال‌سازی...","Activating..."):order.status==="provision_failed"?pick("تلاش دوباره برای فعال‌سازی","Retry activation"):pick("فعال‌سازی اشتراک رایگان","Activate free subscription")}</button>
      </>:!intent?<>
        {methods.length===0?<div className="runtime-error"><b>{pick("روش پرداخت فعالی وجود ندارد.","No payment method is enabled.")}</b><br/><small>{pick("مدیر سیستم باید حداقل کارت‌به‌کارت یا یکی از روش‌های پرداخت ارز دیجیتال را فعال کند.","The administrator must enable card-to-card or a supported crypto payment method.")}</small></div>:<>
          <div className="paymentMethodGrid">{methods.map(row=><button type="button" key={row.id} className={method===row.id?"active":""} onClick={()=>setMethod(row.id)}><b>{row.title||row.id}</b>{row.asset&&<small>{row.crypto_discount_percent?`${row.crypto_discount_percent}% ${pick("تخفیف", "discount")} · `:""}{row.rate_toman?`${money(row.rate_toman)} / ${row.asset}`:row.network||row.asset}</small>}</button>)}</div>
          <button className="primary paymentMainAction" disabled={!method||busy} onClick={()=>void createIntent()}>{busy?pick("در حال آماده‌سازی...","Preparing..."):pick("ادامه پرداخت","Continue payment")}</button>
        </>}
      </>:<form onSubmit={submit} className="paymentIntentBody">
        <div className="paymentDestination">
          <div><span>{pick("روش","Method")}</span><b>{currentMethod?.title||intent.method}</b></div>
          {intent.method==="card_to_card"?<>
            <div><span>{pick("مبلغ دقیق","Exact amount")}</span><b>{money(intent.payable_amount_toman||intent.amount_toman||order.amount_toman)}</b><button type="button" title={pick("کپی مبلغ دقیق","Copy exact amount")} onClick={()=>void copy("card-amount",String(intent.payable_amount_toman||intent.amount_toman||order.amount_toman))}>{copied==="card-amount"?"✓":pick("کپی مبلغ","Copy amount")}</button></div>
            <small>{pick("فقط مبلغ دقیق بالا را واریز کنید؛ مبلغ رُند خودکار تأیید نمی‌شود.","Transfer the exact amount shown; rounded transfers cannot be auto-verified.")}</small>
            <div><span>{pick("شماره کارت","Card number")}</span><b dir="ltr">{currentMethod?.card_number||"—"}</b>{currentMethod?.card_number&&<button type="button" onClick={()=>void copy("card",currentMethod.card_number!)}>{copied==="card"?"✓":"⧉"}</button>}</div>
            <div><span>{pick("به نام","Card holder")}</span><b>{currentMethod?.card_holder||"—"}</b></div>
            {currentMethod?.card_sheba&&<div><span>{pick("شماره شبا","IBAN")}</span><b dir="ltr" className="breakAll">{currentMethod.card_sheba}</b><button type="button" title={pick("کپی شماره شبا","Copy IBAN")} onClick={()=>void copy("sheba",currentMethod.card_sheba!)}>{copied==="sheba"?"✓":"⧉"}</button></div>}{currentMethod?.card_sheba&&<div className="runtime-error" role="note"><strong>{pick("توجه: واریز به شماره شبا فقط از طریق سامانه پل (انتقال لحظه‌ای) انجام شود. از پایا و ساتنا استفاده نکنید.","Important: IBAN transfers must use the instant POL system only. Do not use PAYA or SATNA.")}</strong></div>}
          </>:<>
            {cryptoDiscount>0&&<>
              <div><span>{pick("قیمت کارت‌به‌کارت","Card price")}</span><b>{money(cryptoOriginal)}</b></div>
              <div><span>{pick("تخفیف پرداخت کریپتو","Crypto discount")}</span><b>{cryptoDiscount.toLocaleString("fa-IR")}% · -{money(cryptoDiscountAmount)}</b></div>
              <div><span>{pick("مبلغ بعد از تخفیف","Discounted price")}</span><b>{money(cryptoDiscounted)}</b></div>
            </>}
            <div><span>{pick("مقدار دقیق ارز","Exact crypto amount")}</span><b dir="ltr">{cryptoAmount||"—"} {cryptoAsset}</b>{cryptoAmount&&<button type="button" onClick={()=>void copy("amount",cryptoAmount)}>{copied==="amount"?"✓":"⧉"}</button>}</div>
            <div><span>{pick("نرخ ثبت‌شده برای این سفارش","Frozen quote rate")}</span><b>{intent.crypto_rate_toman?`${money(intent.crypto_rate_toman)} / ${cryptoAsset}`:"—"}</b></div>
            <div><span>{pick("آدرس کیف پول","Wallet address")}</span><b dir="ltr" className="breakAll">{currentMethod?.address||"—"}</b>{currentMethod?.address&&<button type="button" onClick={()=>void copy("addr",currentMethod.address!)}>{copied==="addr"?"✓":"⧉"}</button>}</div>
          </>}
        </div>
        {["pending_payment","payment_submitted"].includes(intent.status)&&<div className="paymentSubmitFields">{intent.method==="card_to_card"?<>
          {currentMethod?.card_sheba&&<label className="wide"><span>{pick("نوع واریز","Transfer type")}</span><select value={usingPol?"pol":"card"} onChange={e=>setPolTransfer(e.target.value==="pol")}><option value="card">{pick("کارت به کارت","Card to card")}</option><option value="pol">{pick("پل (انتقال لحظه‌ای به شبا)","POL (instant IBAN transfer)")}</option></select></label>}
          {!usingPol&&<label><span>{pick("۴ رقم آخر کارت","Last 4 card digits")}</span><input dir="ltr" maxLength={4} value={last4} onChange={e=>setLast4(e.target.value.replace(/\D/g,""))} required/></label>}
          <label><span>{pick("تاریخ انتقال","Transfer date")}</span><input dir="ltr" type="date" value={transferDate} onChange={e=>setTransferDate(e.target.value)} required/></label>
          <label><span>{pick("ساعت انتقال","Transfer time")}</span><input dir="ltr" type="time" value={transferTime} onChange={e=>setTransferTime(e.target.value)} required/></label>
          <label><span>{pick("کد پیگیری","Tracking code")}</span><input dir="ltr" value={tracking} onChange={e=>setTracking(e.target.value)} required={usingPol}/></label>
          <label className="wide paymentReceiptField"><span>{pick("رسید پرداخت","Payment receipt")}</span><div className={`paymentReceiptPicker ${receiptFile||intent.has_receipt?"ready":""}`}><input key={receiptKey} type="file" accept="image/jpeg,image/png,image/webp,image/gif,application/pdf" onChange={e=>selectReceipt(e.target.files?.[0]||null)} required={!intent.has_receipt}/><div><b>{receiptFile?receiptFile.name:intent.has_receipt?pick("رسید قبلاً ثبت شده است","Receipt already uploaded"):pick("تصویر رسید را انتخاب کنید","Choose receipt image")}</b><small>{pick("JPG، PNG، WEBP، GIF یا PDF تا ۱۲ مگابایت","JPG, PNG, WEBP, GIF or PDF up to 12 MB")}</small></div><i>{receiptFile||intent.has_receipt?"✓":"↑"}</i></div></label>
        </>:<label className="wide"><span>{pick("هش تراکنش (TXID)","Transaction hash (TXID)")}</span><input dir="ltr" value={txid} onChange={e=>setTxid(e.target.value)} placeholder={pick("هش تراکنش را از کیف پول کپی و وارد کنید","Paste the transaction hash from your wallet")} autoComplete="off" required/><small>{pick("پس از انتقال ارز، هش تراکنش را وارد کرده و دکمه ثبت هش تراکنش را بزنید.","After sending the crypto, paste the hash and press Submit transaction hash.")}</small></label>}</div>}
        {["pending_payment","payment_submitted"].includes(intent.status)&&<button className="primary paymentMainAction" disabled={busy}>{busy?pick("در حال ثبت...","Submitting..."):isCrypto?pick("ثبت هش تراکنش (TXID)","Submit transaction hash (TXID)"):pick("ثبت اطلاعات پرداخت","Submit payment details")}</button>}
        {["awaiting_review","approved","auto_verified"].includes(intent.status)&&<div className="paymentStateOk"><b>{statusFa(intent.status)}</b>{intent.has_receipt&&<small>{pick("رسید پرداخت ثبت شده است.","Payment receipt uploaded.")}</small>}{isCrypto&&intent.status==="awaiting_review"&&<small>{pick("TXID به‌صورت خودکار روی شبکه بررسی می‌شود.","TXID is being verified automatically on-chain.")}</small>}</div>}
      </form>}
    </Card>}

    <section className="paymentHistorySection"><div className="sectionMiniHead"><b>{pick("تاریخچه پرداخت","Payment history")}</b></div>{intents.length===0?<Card><p className="muted">{pick("پرداختی ثبت نشده است.","No payments yet.")}</p></Card>:<div className="customer-list">{intents.map(x=>{const asset=String(x.crypto_asset||(String(x.method||"").startsWith("usdt_")?"USDT":""));const amount=x.crypto_amount||x.crypto_amount_usdt;return <Card key={x.id} className="customer-list-row"><div><b>#{x.id}</b><small>{paymentDateTehran(x.created_at)}</small></div><div><span>{pick("سفارش","Order")}</span><b>#{x.order_id||"—"}</b></div><div><span>{pick("روش","Method")}</span><b>{x.method||x.payment_method||"—"}</b>{amount&&asset&&<small dir="ltr">{amount} {asset}</small>}{Number(x.crypto_discount_percent||0)>0&&<small>{Number(x.crypto_discount_percent).toLocaleString("fa-IR")}% {pick("تخفیف کریپتو","crypto discount")} · {money(x.discounted_amount_toman||x.base_amount_toman)}</small>}</div>{x.has_receipt&&<div><span>{pick("رسید","Receipt")}</span><b className="receiptHistoryOk">✓ {pick("ثبت شده","Uploaded")}</b></div>}<Badge tone={["approved","auto_verified"].includes(x.status)?"ok":["rejected"].includes(x.status)?"bad":"warn"}>{statusFa(x.status)}</Badge></Card>})}</div>}</section>
    <div className="customer-actions"><Link href="/panel/orders" className="ghost">{pick("سفارش‌ها","Orders")}</Link><Link href="/panel/buy" className="primary">{pick("خرید اشتراک","Buy subscription")}</Link></div>
  </div>;
}

export function CustomerPaymentsRuntime(){return <PortalShell type="customer" active="/panel/payments"><CustomerPaymentsBody/></PortalShell>;}
