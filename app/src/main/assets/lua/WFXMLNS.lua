--[[----------------------------------------------------------------------------

WFXMLNS.lua
 
--------------------------------------------------------------------------------

ADOBE CONFIDENTIAL
------------------
Copyright 2016 Adobe Systems Incorporated
All Rights Reserved.

NOTICE: All information contained herein is, and remain the property of
Adobe Systems Incorporated and its suppliers, if any. The intellectual and
technical concepts contained herein are proprietary to Adobe Systems
Incorporated and its suppliers and may be covered by U.S. and Foreign
Patents, patents in process, and are protected by trade secret or copyright
law.  Dissemination of this information or reproduction of this material is
strictly forbidden unless prior written permission is obtained from
Adobe Systems Incorporated.

------------------------------------------------------------------------------]]

--[[!
	\brief WFXMLNS class represents the consolidated list
	of metadata namespaces in use, in WF. 
	
	When you start using a new namespace, please uncomment
	the corresponding ns in this file and use it through
	this class instead of redefining the same.
]]--


local WFXMLNS = {}

WFXMLNS.dc="http://purl.org/dc/elements/1.1/"
WFXMLNS.dm="http://ns.adobe.com/xmp/1.0/DynamicMedia/"
WFXMLNS.dng="http://ns.adobe.com/dng/1.0/"
WFXMLNS.exif="http://ns.adobe.com/exif/1.0/"
--WFXMLNS.iX="http://ns.adobe.com/iX/1.0/"
--WFXMLNS.pdf="http://ns.adobe.com/pdf/1.3/"
WFXMLNS.photoshop="http://ns.adobe.com/photoshop/1.0/"
--WFXMLNS.rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#"
--WFXMLNS.stDim="http://ns.adobe.com/xap/1.0/sType/Dimensions#"
--WFXMLNS.stDsp="http://ns.adobe.com/xap/1.0/sType/FileDisposition#"
WFXMLNS.stEvt="http://ns.adobe.com/xap/1.0/sType/ResourceEvent#"
--WFXMLNS.stFnt="http://ns.adobe.com/xap/1.0/sType/Font#"
--WFXMLNS.stJob="http://ns.adobe.com/xap/1.0/sType/Job#"
--WFXMLNS.stRef="http://ns.adobe.com/xap/1.0/sType/ResourceRef#"
--WFXMLNS.stRes="http://ns.adobe.com/xap/1.0/sType/Resolution#"
--WFXMLNS.stRit="http://ns.adobe.com/xap/1.0/sType/Right#"
--WFXMLNS.stTrk="http://ns.adobe.com/xap/1.0/sType/TrackDesc#"
--WFXMLNS.stVer="http://ns.adobe.com/xap/1.0/sType/Version#"
WFXMLNS.tiff="http://ns.adobe.com/tiff/1.0/"
--WFXMLNS.x="adobe:ns:meta/"
WFXMLNS.xap="http://ns.adobe.com/xap/1.0/"
--WFXMLNS.xapBJ="http://ns.adobe.com/xap/1.0/bj/"
--WFXMLNS.xapDyn="http://ns.adobe.com/xap/1.0/dyn/"
--WFXMLNS.xapDynA="http://ns.adobe.com/xap/1.0/dyn/a/"
--WFXMLNS.xapDynV="http://ns.adobe.com/xap/1.0/dyn/v/"
--WFXMLNS.xapG="http://ns.adobe.com/xap/1.0/g/"
--WFXMLNS.xapGImg="http://ns.adobe.com/xap/1.0/g/img/"
WFXMLNS.xmpMM="http://ns.adobe.com/xap/1.0/mm/"
WFXMLNS.xapRights="http://ns.adobe.com/xap/1.0/rights/"
--WFXMLNS.xapS="http://ns.adobe.com/xap/1.0/s/"
--WFXMLNS.xapT="http://ns.adobe.com/xap/1.0/t/"
--WFXMLNS.xapTPg="http://ns.adobe.com/xap/1.0/t/pg/"
--WFXMLNS.xdp="http://ns.adobe.com/xdp/"
--WFXMLNS.xfa="http://www.xfa.org/schema/xci/1.0/"
--WFXMLNS.jdf="http://ns.adobe.com/JDF"
--WFXMLNS.xfdf="http://ns.adobe.com/xfdf/"
WFXMLNS.Iptc4xmpCore="http://iptc.org/std/Iptc4xmpCore/1.0/xmlns/"
WFXMLNS.Iptc4xmpExt="http://iptc.org/std/Iptc4xmpExt/2008-02-29/"
WFXMLNS.aux="http://ns.adobe.com/exif/1.0/aux/"
--WFXMLNS.plus="http://ns.useplus.org/ldf/xmp/1.0/"

WFXMLNS.crs="http://ns.adobe.com/camera-raw-settings/1.0/"
--WFXMLNS.crss="http://ns.adobe.com/camera-raw-saved-settings/1.0/"
--WFXMLNS.crx="http://ns.adobe.com/lightroom-settings-experimental/1.0/"
--WFXMLNS.lr="http://ns.adobe.com/lightroom/1.0/"
WFXMLNS.vfs="http://ns.adobe.com/video-foundation-settings/1.0/"

WFXMLNS.mwgRegions="http://www.metadataworkinggroup.com/schemas/regions/"
WFXMLNS.stArea="http://ns.adobe.com/xmp/sType/Area#"

return WFXMLNS
