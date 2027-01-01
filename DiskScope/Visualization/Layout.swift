import Foundation
/// One drawn shape. Items too small to draw are combined, so the areas still add up to the folder.
struct MapShape:Sendable,Equatable{
    enum Form:Sendable,Equatable{
        case rect(CGRect)
        /// Angles in radians, clockwise from the top. Ring 0 is next to the centre.
        case arc(start:Double,end:Double,ring:Int)
    }
    var id:Int?
    var folder:Int
    var combined=0
    var bytes:Int64
    var form:Form
    var depth:Int
    var container=false
    var rect:CGRect{if case .rect(let r)=form{return r};return .zero}
}
struct MapSource:Sendable{
    var tree:Tree
    var metric:Metric
    var hidden:Bool
    /// Children with a size, largest first.
    func children(_ id:Int)->[(id:Int,bytes:Int64)]{
        guard tree.nodes[id].info.folder else{return []}
        var result=[(id:Int,bytes:Int64)](),i=tree.nodes[id].first
        while i>=0{
            let n=tree.nodes[i],size=metric.value(n)
            if size>0 && (hidden || !n.hidden){result.append((i,size))}
            i=n.next
        }
        return result.sorted{$0.bytes==$1.bytes ? $0.id<$1.id:$0.bytes>$1.bytes}
    }
}
/// Squarified treemap after Bruls, Huizing and van Wijk.
enum TreemapLayout{
    static func squarify(_ values:[Double],in area:CGRect)->[CGRect]{
        let total=values.reduce(0,+)
        guard total>0,area.width>0,area.height>0 else{return values.map{_ in CGRect(origin:area.origin,size:.zero)}}
        let scale=Double(area.width*area.height)/total
        var free=area,result=[CGRect](),i=0
        result.reserveCapacity(values.count)
        func worst(_ sum:Double,_ largest:Double,_ smallest:Double,_ side:Double)->Double{
            guard smallest>0 else{return .infinity}
            return max(side*side*largest/(sum*sum),sum*sum/(side*side*smallest))
        }
        while i<values.count{
            let side=Double(min(free.width,free.height))
            guard side>0 else{result+=Array(repeating:CGRect(origin:free.origin,size:.zero),count:values.count-i);break}
            let first=values[i]*scale
            var end=i+1,sum=first
            while end<values.count{
                let next=values[end]*scale
                if worst(sum,first,values[end-1]*scale,side)<worst(sum+next,first,next,side){break}
                sum+=next;end+=1
            }
            let thickness=min(sum/side,Double(max(free.width,free.height)))
            let wide=free.width>=free.height
            var at=wide ? Double(free.minY):Double(free.minX)
            for k in i..<end{
                let length=sum>0 ? values[k]*scale/sum*side:0
                result.append(wide ? CGRect(x:free.minX,y:at,width:thickness,height:length):CGRect(x:at,y:free.minY,width:length,height:thickness))
                at+=length
            }
            if wide{free.origin.x+=thickness;free.size.width=max(0,free.width-thickness)}
            else{free.origin.y+=thickness;free.size.height=max(0,free.height-thickness)}
            i=end
        }
        return result
    }
    static let header=19.0
    static func shapes(_ source:MapSource,folder:Int,area:CGRect,smallest:Double=36,levels:Int=3)->[MapShape]{
        var result=[MapShape]()
        func fill(_ id:Int,_ rect:CGRect,_ depth:Int){
            let items=source.children(id),total=items.reduce(0.0){$0+Double($1.bytes)}
            guard total>0,rect.width>2,rect.height>2 else{return}
            let unit=Double(rect.width*rect.height)/total
            var shown=min(items.count,2000)
            while shown>0 && Double(items[shown-1].bytes)*unit<smallest{shown-=1}
            let rest=items[shown...].reduce(Int64(0)){Tree.addSize($0,$1.bytes)}
            var values=items[..<shown].map{Double($0.bytes)}
            if rest>0{values.append(Double(rest))}
            for (k,box) in squarify(values,in:rect).enumerated(){
                if k==shown{result.append(MapShape(id:nil,folder:id,combined:items.count-shown,bytes:rest,form:.rect(box),depth:depth));continue}
                let item=items[k]
                let nested=depth+1<levels && box.width>=70 && box.height>=54 && source.tree.nodes[item.id].info.folder && source.tree.nodes[item.id].first>=0
                result.append(MapShape(id:item.id,folder:id,bytes:item.bytes,form:.rect(box),depth:depth,container:nested))
                if nested{fill(item.id,CGRect(x:box.minX+3,y:box.minY+header,width:box.width-6,height:box.height-header-3),depth+1)}
            }
        }
        fill(folder,area,0);return result
    }
}
enum SunburstLayout{
    /// Angles are proportional to the size within the centre folder on every ring.
    static func shapes(_ source:MapSource,folder:Int,rings:Int=5,smallest:Double = .pi/240)->[MapShape]{
        var result=[MapShape]()
        func fill(_ id:Int,_ start:Double,_ end:Double,_ ring:Int){
            let items=source.children(id),total=items.reduce(0.0){$0+Double($1.bytes)}
            guard total>0,ring<rings else{return}
            // Shared hard links can make the children add up to more than the folder itself.
            let unit=(end-start)/total
            var at=start,shown=0
            for item in items{
                let angle=Double(item.bytes)*unit
                if angle<smallest{break}
                result.append(MapShape(id:item.id,folder:id,bytes:item.bytes,form:.arc(start:at,end:at+angle,ring:ring),depth:ring))
                fill(item.id,at,at+angle,ring+1);at+=angle;shown+=1
            }
            let rest=items[shown...].reduce(Int64(0)){Tree.addSize($0,$1.bytes)}
            if rest>0 && end-at>0.002{result.append(MapShape(id:nil,folder:id,combined:items.count-shown,bytes:rest,form:.arc(start:at,end:end,ring:ring),depth:ring))}
        }
        fill(folder,0,2 * .pi,0);return result
    }
    static func hit(_ shapes:[MapShape],angle:Double,ring:Int)->Int?{
        shapes.firstIndex{if case .arc(let a,let b,let r)=$0.form{return r==ring && angle>=a && angle<b};return false}
    }
}
