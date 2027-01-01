import Foundation
/// An array of items in memory mapped directly from the system, with value semantics like Array.
/// The allocator keeps freed blocks of this size in its own cache, so each replaced scan result would stay in memory.
struct ItemStore:RandomAccessCollection,MutableCollection,ExpressibleByArrayLiteral,Sendable{
    /// Shared between copies. It is changed only while exactly one copy refers to it.
    private final class Block:@unchecked Sendable{
        let base:UnsafeMutablePointer<Item>,capacity:Int,bytes:Int
        var count=0
        init(_ wanted:Int){
            let page=Int(getpagesize()),size=Swift.max(1,wanted)*MemoryLayout<Item>.stride
            bytes=(size+page-1)/page*page
            // Pages that are never written cost no memory.
            guard let p=mmap(nil,bytes,PROT_READ|PROT_WRITE,MAP_ANON|MAP_PRIVATE,-1,0),p != MAP_FAILED else{fatalError("Out of memory")}
            capacity=bytes/MemoryLayout<Item>.stride
            base=p.bindMemory(to:Item.self,capacity:capacity)
        }
        deinit{base.deinitialize(count:count);munmap(base,bytes)}
    }
    private var block:Block?
    init(){}
    init(arrayLiteral items:Item...){for item in items{append(item)}}
    var startIndex:Int{0}
    var endIndex:Int{block?.count ?? 0}
    /// Makes this copy the only owner, with room for the given number of items.
    private mutating func own(_ wanted:Int){
        // Checked before anything else holds the block, which would count as another owner.
        let unique=isKnownUniquelyReferenced(&block),room=block?.capacity ?? 0
        if unique && room>=wanted{return}
        let count=self.count,next=Block(room>=wanted ? Swift.max(wanted,count):Swift.max(wanted,count*2,64))
        if let old=block{
            if unique{next.base.moveInitialize(from:old.base,count:count);old.count=0}
            else{next.base.initialize(from:old.base,count:count)}
        }
        next.count=count;block=next
    }
    mutating func reserveCapacity(_ n:Int){if n>(block?.capacity ?? 0){own(n)}}
    mutating func append(_ item:Item){
        let n=count
        own(n+1)
        if let block{(block.base+n).initialize(to:item);block.count=n+1}
    }
    subscript(i:Int)->Item{
        _read{
            guard let block,i>=0,i<block.count else{fatalError("Item index out of range")}
            yield block.base[i]
        }
        _modify{
            own(count)
            guard let block,i>=0,i<block.count else{fatalError("Item index out of range")}
            yield &block.base[i]
        }
    }
}
