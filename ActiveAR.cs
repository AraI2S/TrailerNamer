using System;

// Independent of FFmpeg/GUI. Input is a small, full-range gray8 image.
// Ratios are display ratios: the caller supplies DAR including SAR.
public static class TrailerNamerActiveAR
{
    public sealed class Result
    {
        public string Kind = "UNCERTAIN";
        public string Reason = "";
        public double Ratio;
        public int Left, Top, Right, Bottom;
    }
    private static int Edge(int[] counts, int min, bool reverse)
    {
        int n=counts.Length;
        for(int k=0;k<n-2;k++)
        {
            int i=reverse?n-1-k:k, d=reverse?-1:1;
            if(counts[i]>=min && counts[i+d]>=min && counts[i+2*d]>=min) return i;
        }
        return -1;
    }
    private static bool BlackRows(byte[] a,int w,int start,int stop)
    {
        if(stop<=start) return true;
        long sum=0,sq=0; int bright=0,n=(stop-start)*w;
        for(int i=start*w;i<stop*w;i++) {int v=a[i];sum+=v;sq+=v*v;if(v>28)bright++;}
        double mean=(double)sum/n, variance=(double)sq/n-mean*mean;
        return mean<=20 && variance<=25 && (double)bright/n<=0.005;
    }
    public static Result Inspect(byte[] a,int w,int h,double dar)
    {
        Result r=new Result();
        if(a==null || w<32 || h<32 || a.Length!=w*h || dar<=0){r.Reason="invalid sample";return r;}
        int[] rows=new int[h],cols=new int[w];
        for(int y=0;y<h;y++) for(int x=0;x<w;x++)
            if(a[y*w+x]>24){rows[y]++;cols[x]++;}
        int left=Edge(cols,Math.Max(3,(int)Math.Ceiling(h*.075)),false);
        int right=Edge(cols,Math.Max(3,(int)Math.Ceiling(h*.075)),true);
        int top=Edge(rows,Math.Max(3,(int)Math.Ceiling(w*.075)),false);
        int bottom=Edge(rows,Math.Max(3,(int)Math.Ceiling(w*.075)),true);
        if(left<0||right<left||top<0||bottom<top){r.Reason="dark or sparse";return r;}
        if(left<=3)left=0;if(w-1-right<=3)right=w-1;
        if(top<=2)top=0;if(h-1-bottom<=2)bottom=h-1;
        r.Left=left;r.Right=right;r.Top=top;r.Bottom=bottom;
        int aw=right-left+1,ah=bottom-top+1;
        r.Ratio=dar*((double)aw/w)/((double)ah/h);
        // Only full-width, nearly centered, horizontal letterbox transitions count.
        // In particular, a 1.50:1 image pillarboxed inside a 1.90:1 raster is NOT evidence.
        if(left>w*.03 || w-1-right>w*.03 || aw<w*.95){r.Reason="pillarbox or uncertain lateral edge";return r;}
        int upper=top,lower=h-1-bottom;
        if(Math.Abs(upper-lower)>Math.Max(4,h*.025)){r.Reason="asymmetric or uncertain bars";return r;}
        // Ignore one boundary row, where resize ringing or edge blending may occur.
        if(!BlackRows(a,w,0,Math.Max(0,top-1)) || !BlackRows(a,w,Math.Min(h,bottom+2),h))
        {r.Reason="margins not uniformly black";return r;}
        long sum=0,sq=0;int bright=0,n=aw*ah;int[] tiles=new int[9],tileN=new int[9];
        for(int y=top;y<=bottom;y++) for(int x=left;x<=right;x++)
        {
            int v=a[y*w+x],t=Math.Min(2,3*(y-top)/ah)*3+Math.Min(2,3*(x-left)/aw);
            sum+=v;sq+=v*v;tileN[t]++;if(v>40){bright++;tiles[t]++;}
        }
        double mean=(double)sum/n,variance=(double)sq/n-mean*mean;
        int occupied=0;for(int i=0;i<9;i++)if(tileN[i]>0 && (double)tiles[i]/tileN[i]>=.08)occupied++;
        if((double)bright/n<.23 || variance<144 || occupied<7){r.Reason="dark, flat, or text-like frame";return r;}
        if(r.Ratio>=1.82 && r.Ratio<=1.96){r.Kind="TALL";r.Reason="near 1.85/1.90";}
        else if(r.Ratio>=2.10 && r.Ratio<=2.80 && upper>=4 && lower>=4 && upper+lower>=h*.07)
        {r.Kind="WIDE";r.Reason="wide active image with horizontal bars";}
        else r.Reason="other active ratio";
        return r;
    }
}
