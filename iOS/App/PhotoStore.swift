import Foundation
import ImageIO
import GRDB

struct SavedPhoto: Sendable {
    let data: Data
    let region: PhotoRegion

    // Apply EXIF orientation before cropping. Never decode the source at full resolution just for preview.
    static func preview(_ data:Data,region:PhotoRegion = PhotoRegion()) throws -> CGImage {
        guard !data.isEmpty, let image = CGImageSourceCreateWithData(data as CFData,nil),
              CGImageSourceGetType(image) != nil, CGImageSourceGetCount(image) > 0,
              let meta = CGImageSourceCopyPropertiesAtIndex(image,0,nil) as? [CFString:Any],
              let width = meta[kCGImagePropertyPixelWidth] as? Int, width > 0,
              let height = meta[kCGImagePropertyPixelHeight] as? Int, height > 0 else { throw ScanFailure.image }
        let options: [CFString:Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways:true,
            kCGImageSourceCreateThumbnailWithTransform:true,
            kCGImageSourceThumbnailMaxPixelSize:min(1536,max(width,height))
        ]
        guard let upright = CGImageSourceCreateThumbnailAtIndex(image,0,options as CFDictionary),
              let area = region.crop.pixels(upright.width,upright.height),
              let result = upright.cropping(to:area) else { throw ScanFailure.image }
        return result
    }
}

private struct ManagedPhoto: Decodable, FetchableRecord, Sendable {
    let id, relative_path: String
    let byte_count: Int

    func location(in folder:URL) throws -> URL {
        guard UUID(uuidString:id) != nil, relative_path == id+".image", byte_count > 0 else {
            throw ImportFailure.invalid
        }
        return folder.appendingPathComponent(relative_path)
    }

    func read(in folder:URL) throws -> Data {
        let url = try location(in:folder)
        let attributes = try url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
        guard attributes.isRegularFile == true, attributes.isSymbolicLink == false,
              attributes.fileSize == byte_count else { throw ImportFailure.unavailable }
        let result = try Data(contentsOf:url)
        guard result.count == byte_count else { throw ImportFailure.unavailable }
        return result
    }
}

private enum PhotoSQL {
    static let insertPhotoDraft = """
        INSERT INTO draft(slot,id,kind,title,body,asset_id,image_transform,updated_at)
        SELECT 1,:id,'image',:title,:body,:aid,:transform,:now
        WHERE NOT EXISTS(SELECT 1 FROM draft)
          AND NOT EXISTS(SELECT 1 FROM operation_receipt WHERE operation_id=:id)
        """
    static let updatePhotoDraft = """
        UPDATE draft SET body=:body,title=:title,asset_id=:aid,image_transform=:transform,
               revision=revision+1,updated_at=:now
        WHERE slot=1 AND id=:id AND kind='image' AND revision=:rev
        """
    static let removePhotoDraft = """
        DELETE FROM draft WHERE slot=1 AND kind='image' AND id=:id AND revision=:rev AND asset_id=:aid
        """
    static let retireAsset = """
        UPDATE asset SET state='pending_delete' WHERE id=:aid AND state<>'pending_delete'
          AND NOT EXISTS(SELECT 1 FROM draft WHERE asset_id=:aid)
          AND NOT EXISTS(SELECT 1 FROM material WHERE asset_id=:aid)
        """
}

extension UserStore {
    private var photoFolder: URL {
        URL(fileURLWithPath:queue.path).deletingLastPathComponent()
    }

    static func retirePhoto(_ id:String,db:Database) throws {
        try db.execute(sql:PhotoSQL.retireAsset,arguments:["aid":id])
        guard db.changesCount == 1 else { throw ImportFailure.stale }
    }

    // The sole StudyDatabase actor serializes staging, retirement and this sweep. No user paths.
    func reclaimPhotos() {
        let stale = try? queue.write { db -> [ManagedPhoto] in
            try db.execute(sql:"""
                UPDATE asset SET state='pending_delete' WHERE state='staged'
                  AND NOT EXISTS(SELECT 1 FROM material WHERE asset_id=asset.id)
                  AND NOT EXISTS(SELECT 1 FROM draft WHERE asset_id=asset.id)
                """)
            return try ManagedPhoto.fetchAll(db,sql:"""
                SELECT * FROM asset WHERE state='pending_delete'
                  AND NOT EXISTS(SELECT 1 FROM material WHERE asset_id=asset.id)
                  AND NOT EXISTS(SELECT 1 FROM draft WHERE asset_id=asset.id)
                """)
        }
        for item in stale ?? [] {
            do {
                let folder = photoFolder
                let url = try item.location(in:folder)
                let fm = FileManager.default
                for file in [url,url.appendingPathExtension("partial")] {
                    guard try fm.contentsOfDirectory(atPath:folder.path).contains(file.lastPathComponent) else { continue }
                    let props = try file.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey])
                    guard props.isRegularFile == true, props.isSymbolicLink == false else { throw ImportFailure.invalid }
                    try fm.removeItem(at:file)
                }
                try queue.write { db in
                    try db.execute(sql:"DELETE FROM asset WHERE id=? AND state='pending_delete'",arguments:[item.id])
                }
            } catch { continue } // retain the registration for a future retry
        }
    }

    func stagePhoto(_ data:Data) throws -> String {
        _ = try SavedPhoto.preview(data)
        let folder = photoFolder
        let attrs = try FileManager.default.attributesOfFileSystem(forPath:folder.path)
        guard let bytes = (attrs[.systemFreeSize] as? NSNumber)?.int64Value else { throw StoreLayout.Failure.capacity }
        try StoreLayout.requireSpace(bytes-Int64(data.count))
        let id = UUID().uuidString.lowercased()
        let item = ManagedPhoto(id:id,relative_path:id+".image",byte_count:data.count)
        let url = try item.location(in:folder)
        let temp = url.appendingPathExtension("partial")
        let now = Int64(Date().timeIntervalSince1970*1000)
        try queue.write { db in
            try db.execute(sql:"INSERT INTO asset VALUES (?,'staged',?,?,?)",
                           arguments:[id,item.relative_path,item.byte_count,now])
        }
        try data.write(to:temp,options:[.withoutOverwriting,.completeFileProtection])
        try FileManager.default.moveItem(at:temp,to:url)
        guard try item.read(in:folder) == data else { throw ImportFailure.unavailable }
        return id
    }

    static func promotePhoto(_ id:String,db:Database) throws {
        try db.execute(sql:"UPDATE asset SET state='ready' WHERE id=? AND state='staged'",arguments:[id])
        guard db.changesCount == 1 else { throw ImportFailure.stale }
    }

    func bindPhoto(_ base:TextDraft,data:Data,region:PhotoRegion,body:String) throws -> TextDraft {
        let transform = try region.encoded()
        let text = TextInput.lines(body)
        guard base.revision == 0 || base.kind == "image" else { throw ImportFailure.stale }
        defer { reclaimPhotos() }
        let id = try stagePhoto(data)
        let now = Int64(Date().timeIntervalSince1970*1000)
        return try queue.write { db in
            try Self.promotePhoto(id,db:db)
            if base.revision == 0 {
                try db.execute(sql:PhotoSQL.insertPhotoDraft,arguments:["id":base.id,"aid":id,"transform":transform,
                    "title":base.title,"body":text,"now":now])
            } else {
                try db.execute(sql:PhotoSQL.updatePhotoDraft,arguments:["id":base.id,"rev":base.revision,"aid":id,
                    "transform":transform,"title":base.title,"body":text,"now":now])
            }
            guard db.changesCount == 1, let result = try Self.draft(db) else { throw ImportFailure.stale }
            if let old = base.asset_id { try Self.retirePhoto(old,db:db) }
            return result
        }
    }

    static func clearPhotoDraft(_ base:TextDraft,db:Database) throws {
        guard let old = base.asset_id else { throw ImportFailure.invalid }
        try db.execute(sql:PhotoSQL.removePhotoDraft,arguments:["id":base.id,"rev":base.revision,"aid":old])
        guard db.changesCount == 1 else { throw ImportFailure.stale }
        try Self.retirePhoto(old,db:db)
    }

    func draftPhoto(_ base:TextDraft) throws -> SavedPhoto {
        let file = try queue.read { db -> ManagedPhoto in
            guard let value = try ManagedPhoto.fetchOne(db,sql:"""
                SELECT a.* FROM asset a JOIN draft d ON d.asset_id=a.id
                WHERE a.state='ready' AND d.id=? AND d.revision=? AND a.id=?
                """,arguments:[base.id,base.revision,base.asset_id]) else { throw ImportFailure.stale }
            return value
        }
        return try SavedPhoto(data:file.read(in:photoFolder),region:PhotoRegion.decode(base.image_transform))
    }

    func materialPhoto(_ id:String) throws -> SavedPhoto {
        let (file,transform) = try queue.read { db -> (ManagedPhoto,String?) in
            guard let row = try Row.fetchOne(db,sql:"""
                SELECT a.*,m.image_transform FROM asset a JOIN material m ON m.asset_id=a.id
                WHERE m.id=? AND a.state='ready'
                """,arguments:[id]) else { throw ImportFailure.unavailable }
            return (try ManagedPhoto(row:row),row["image_transform"])
        }
        return try SavedPhoto(data:file.read(in:photoFolder),region:PhotoRegion.decode(transform))
    }
}
